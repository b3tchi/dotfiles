//go:build linux

package lsp

import (
	"os/exec"
	"syscall"
)

// setDeathSignal makes the kernel SIGKILL markdown-oxide when the server
// dies, even by SIGKILL, where no cleanup of ours can run (dotfiles-uxvk).
//
// Pdeathsig fires when the OS thread that forked the child exits, not only
// the process. The Go runtime keeps its threads for the process's life
// unless a goroutine exits while locked to its thread (LockOSThread); this
// server never does that, so the signal fires only when the server exits.
func setDeathSignal(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Pdeathsig: syscall.SIGKILL}
}

func hasDeathSignal(cmd *exec.Cmd) bool {
	return cmd.SysProcAttr != nil && cmd.SysProcAttr.Pdeathsig == syscall.SIGKILL
}
