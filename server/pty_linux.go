package main

import (
	"fmt"
	"os"
	"os/exec"
	"syscall"
	"unsafe"
)

// startPTY arranca cmd con una terminal propia y devuelve el otro extremo.
// Cerrarlo le avisa a cmd que ya nadie mira, como al cerrar una ventana.
func startPTY(cmd *exec.Cmd, cols, rows uint16) (*os.File, error) {
	p, err := os.OpenFile("/dev/ptmx", os.O_RDWR|syscall.O_NOCTTY|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, err
	}
	var n, unlock int32
	if err = ioctl(p, syscall.TIOCSPTLCK, unsafe.Pointer(&unlock)); err == nil {
		err = ioctl(p, syscall.TIOCGPTN, unsafe.Pointer(&n))
	}
	if err == nil {
		err = resizePTY(p, cols, rows)
	}
	var tty *os.File
	if err == nil {
		tty, err = os.OpenFile(fmt.Sprintf("/dev/pts/%d", n), os.O_RDWR|syscall.O_NOCTTY, 0)
	}
	if err == nil {
		defer tty.Close()
		cmd.Stdin, cmd.Stdout, cmd.Stderr = tty, tty, tty
		cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true, Setctty: true}
		err = cmd.Start()
	}
	if err != nil {
		p.Close()
		return nil, err
	}
	return p, nil
}

func resizePTY(p *os.File, cols, rows uint16) error {
	size := [4]uint16{rows, cols}
	return ioctl(p, syscall.TIOCSWINSZ, unsafe.Pointer(&size))
}

func ioctl(f *os.File, request uintptr, arg unsafe.Pointer) error {
	// Con Fd() el archivo dejaría de poder cerrarse a media lectura.
	raw, err := f.SyscallConn()
	if err != nil {
		return err
	}
	var no syscall.Errno
	if err := raw.Control(func(fd uintptr) {
		_, _, no = syscall.Syscall(syscall.SYS_IOCTL, fd, request, uintptr(arg))
	}); err != nil {
		return err
	}
	if no != 0 {
		return no
	}
	return nil
}
