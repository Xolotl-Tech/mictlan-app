import Flutter
import LocalAuthentication
import Security
import UIKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    // La revisión de alertas en segundo plano arranca su propio motor.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // iOS exige registrarla antes de terminar de arrancar.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "tech.xolotl.tezcpanel.alerts", earliestBeginInSeconds: 900)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MictlanPhoneKey") {
      let channel = FlutterMethodChannel(
        name: "mictlan/phone_key", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler(PhoneKey.handle)
    }
  }
}

/// Llave para la terminal: no sale del Secure Enclave y cada firma exige Face
/// ID o Touch ID. Si cambia el rostro o las huellas, iOS la da por perdida.
///
/// Quien no los tiene, o los tiene averiados, puede elegir otra que también se
/// conforma con el código del teléfono. Solo existe una de las dos.
enum PhoneKey {
  private static let tag = Data("tech.xolotl.mictlan.terminal".utf8)
  private static let passcodeTag = Data("tech.xolotl.mictlan.terminal.passcode".utf8)
  // Lo que va antes del punto en una llave pública P-256 en DER.
  private static let header = Data([
    0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
    0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
  ])

  private struct Failure: Error { let code: String }

  static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    // Firmar espera a la persona: nunca en el hilo de la pantalla.
    DispatchQueue.global(qos: .userInitiated).async {
      var answer: Any?
      do {
        switch call.method {
        case "options":
          answer = [
            "biometrics": problem(LAContext(), passcode: false) != "none",
            "passcode": problem(LAContext(), passcode: true) == nil,
          ]
        case "read": answer = try find(LAContext()).map { try publicKey($0.key) }
        case "create":
          let a = call.arguments as? [String: Any]
          answer = try publicKey(create(passcode: a?["passcode"] as? Bool ?? false))
        case "sign":
          guard let a = call.arguments as? [String: Any],
            let message = a["message"] as? FlutterStandardTypedData,
            let reason = a["reason"] as? String
          else { throw Failure(code: "failed") }
          answer = FlutterStandardTypedData(bytes: try sign(message.data, reason))
        default: answer = FlutterMethodNotImplemented
        }
      } catch {
        let code = (error as? Failure)?.code ?? "failed"
        answer = FlutterError(code: code, message: nil, details: nil)
      }
      DispatchQueue.main.async { result(answer) }
    }
  }

  private static func find(_ context: LAContext) throws -> (key: SecKey, passcode: Bool)? {
    if let key = try find(tag, context) { return (key, false) }
    return try find(passcodeTag, context).map { ($0, true) }
  }

  private static func find(_ tag: Data, _ context: LAContext) throws -> SecKey? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: tag,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecUseAuthenticationContext as String: context,
      kSecReturnRef as String: true,
    ]
    var item: CFTypeRef?
    switch SecItemCopyMatching(query as CFDictionary, &item) {
    case errSecSuccess: return (item as! SecKey)
    case errSecItemNotFound: return nil
    default: throw Failure(code: "failed")
    }
  }

  private static func publicKey(_ key: SecKey) throws -> String {
    guard let pub = SecKeyCopyPublicKey(key),
      let point = SecKeyCopyExternalRepresentation(pub, nil) as Data?
    else { throw Failure(code: "failed") }
    return (header + point).base64EncodedString()
  }

  /// Por qué el teléfono no podría pedirlo ahora, o nulo si puede.
  private static func problem(_ context: LAContext, passcode: Bool) -> String? {
    var error: NSError?
    let policy: LAPolicy =
      passcode ? .deviceOwnerAuthentication : .deviceOwnerAuthenticationWithBiometrics
    if context.canEvaluatePolicy(policy, error: &error) { return nil }
    if passcode { return "nopasscode" }
    return error?.code == LAError.biometryLockout.rawValue ? "locked" : "none"
  }

  private static func check(_ context: LAContext, passcode: Bool) throws {
    if let code = problem(context, passcode: passcode) { throw Failure(code: code) }
  }

  private static func create(passcode: Bool) throws -> SecKey {
    try check(LAContext(), passcode: passcode)
    for old in [tag, passcodeTag] {
      SecItemDelete([
        kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: old,
      ] as CFDictionary)
    }
    // La del código se pierde si alguien quita el código del teléfono.
    guard let access = SecAccessControlCreateWithFlags(
      nil,
      passcode
        ? kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        : kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      [.privateKeyUsage, passcode ? .userPresence : .biometryCurrentSet], nil)
    else { throw Failure(code: "failed") }
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: passcode ? passcodeTag : tag,
        kSecAttrAccessControl as String: access,
      ] as [String: Any],
    ]
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
      throw Failure(code: "failed")
    }
    return key
  }

  private static func sign(_ message: Data, _ reason: String) throws -> Data {
    let context = LAContext()
    context.localizedReason = reason
    guard let (key, passcode) = try find(context) else { throw Failure(code: "gone") }
    try check(context, passcode: passcode)
    var error: Unmanaged<CFError>?
    if let signature = SecKeyCreateSignature(
      key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data?
    {
      return signature
    }
    let failure = error?.takeRetainedValue() as Error? as NSError?
    if failure?.domain == LAError.errorDomain {
      switch failure?.code {
      case LAError.biometryLockout.rawValue: throw Failure(code: "locked")
      case LAError.authenticationFailed.rawValue, LAError.userCancel.rawValue,
        LAError.userFallback.rawValue, LAError.systemCancel.rawValue,
        LAError.appCancel.rawValue:
        throw Failure(code: "canceled")
      default: break
      }
    }
    if failure?.code == Int(errSecUserCanceled) { throw Failure(code: "canceled") }
    throw Failure(code: "gone")
  }
}
