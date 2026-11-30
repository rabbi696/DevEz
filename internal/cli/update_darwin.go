package cli

import (
	"errors"
	"os/exec"
)

// openUpdateLink hands devez://update to the app; `open` fails when no app handles the scheme.
func openUpdateLink() error {
	if exec.Command("open", updateLink).Run() != nil {
		return errors.New("the DevEz app isn't installed: download it from https://github.com/rabbi696/DevEz/releases to get updates")
	}
	return nil
}
