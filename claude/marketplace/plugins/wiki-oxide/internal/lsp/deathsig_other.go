//go:build !linux

package lsp

import "os/exec"

// No parent-death signal outside Linux: Pool.Close on a clean exit is the
// only cleanup there.
func setDeathSignal(cmd *exec.Cmd) {}

func hasDeathSignal(cmd *exec.Cmd) bool { return false }
