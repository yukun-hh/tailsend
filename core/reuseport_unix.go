//go:build darwin || linux || android

package core

import "syscall"

// SO_REUSEPORT：电脑上和官方 LocalSend 同时开着测试时也能绑上组播端口。
func setReusePort(fd int) { syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_REUSEPORT, 1) }
