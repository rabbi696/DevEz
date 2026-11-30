//go:build darwin || windows

package cli

import "github.com/spf13/cobra"

// updateLink asks the app to update itself; the app's update brings the CLI and daemon along
// (it runs its bundled `devez install` after an update).
const updateLink = "devez://update"

func update(cmd *cobra.Command) error {
	if err := openUpdateLink(); err != nil {
		return err
	}
	cmd.Println("DevEz is checking for updates.")
	return nil
}
