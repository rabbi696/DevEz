package cli

import (
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// Uninstalling leaves the shell profiles as they were before `flock install`.
func TestShellProfileRoundTrip(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("ZDOTDIR", "")

	zshrc := filepath.Join(home, ".zshrc")
	before := "export EDITOR=vim\nalias ll='ls -l'\n"
	if err := os.WriteFile(zshrc, []byte(before), 0o600); err != nil {
		t.Fatal(err)
	}

	if err := addToShellPath("/f/bin", "/f/node-global/current/bin"); err != nil {
		t.Fatal(err)
	}
	// A second install with other directories rewrites the line instead of adding another.
	if err := addToShellPath("/f/bin"); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(zshrc)
	if strings.Count(string(data), profileMarker) != 1 || !strings.Contains(string(data), `export PATH="/f/bin":"$PATH"`) {
		t.Fatalf("profile after install:\n%s", data)
	}

	removed, err := removeFromShellProfiles()
	if err != nil || !removed {
		t.Fatalf("removed %v, err %v", removed, err)
	}
	data, _ = os.ReadFile(zshrc)
	if string(data) != before {
		t.Fatalf("profile after uninstall:\n%q\nwant\n%q", data, before)
	}
	if info, _ := os.Stat(zshrc); info.Mode().Perm() != 0o600 {
		t.Fatalf("permissions changed to %v", info.Mode().Perm())
	}
	// No ~/.bash_profile existed, and none is created.
	if _, err := os.Stat(filepath.Join(home, ".bash_profile")); !os.IsNotExist(err) {
		t.Fatalf(".bash_profile: %v", err)
	}

	if removed, err := removeFromShellProfiles(); err != nil || removed {
		t.Fatalf("second removal: removed %v, err %v", removed, err)
	}
}

func TestShellProfileMigratesFlockMarker(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	path := filepath.Join(home, ".zshrc")
	before := "export EDITOR=vim\n\n# Flock (added by `flock install`)\nexport PATH=\"/old/bin\":\"$PATH\"\n"
	if err := os.WriteFile(path, []byte(before), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := addToShellPath("/new/bin"); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(path)
	if strings.Count(string(data), profileMarker) != 1 || strings.Contains(string(data), "# Flock") {
		t.Fatalf("profile was not migrated: %s", data)
	}
	if removed, err := removeFromShellProfiles(); err != nil || !removed {
		t.Fatalf("remove migrated profile: %v, %v", removed, err)
	}
	data, _ = os.ReadFile(path)
	if string(data) != "export EDITOR=vim\n" {
		t.Fatalf("profile after removal: %q", data)
	}
}

func TestMacInstallUsesDevEzBinaryAndRecognizesLegacyAgent(t *testing.T) {
	root := t.TempDir()
	bin, err := installBinary(root)
	if err != nil {
		t.Fatal(err)
	}
	if bin != filepath.Join(root, "bin", "devez") {
		t.Fatalf("installed binary %q, want bin/devez", bin)
	}
	if err := writeShims(root, bin); err != nil {
		t.Fatal(err)
	}
	if target, err := os.Readlink(filepath.Join(root, "bin", "flock")); err != nil || target != "devez" {
		t.Fatalf("legacy alias: %q, %v", target, err)
	}

	home := t.TempDir()
	t.Setenv("HOME", home)
	agents := filepath.Join(home, "Library", "LaunchAgents")
	if err := os.MkdirAll(agents, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(agents, "dev.flock.daemon.plist"), []byte(""), 0o644); err != nil {
		t.Fatal(err)
	}
	if !serviceInstalled() {
		t.Fatal("legacy agent should count as installed before migration")
	}
	path, err := plistPath()
	if err != nil || filepath.Base(path) != "dev.devez.daemon.plist" {
		t.Fatalf("new agent path: %q, %v", path, err)
	}
}

func TestMacDaemonPlistIsNotInAutoLoadedLaunchAgents(t *testing.T) {
	root := t.TempDir()
	t.Setenv("DEVEZ_HOME", root)
	path, err := plistPath()
	if err != nil {
		t.Fatal(err)
	}
	want := filepath.Join(root, "launchd", launchLabel+".plist")
	if path != want {
		t.Fatalf("daemon plist %q, want %q so launchd does not restart it at login", path, want)
	}
}

func TestInstallServiceRemovesAutoLoadedAgent(t *testing.T) {
	home := t.TempDir()
	root := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("DEVEZ_HOME", root)
	old := filepath.Join(home, "Library", "LaunchAgents", launchLabel+".plist")
	if err := os.MkdirAll(filepath.Dir(old), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(old, []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}
	bin := t.TempDir()
	script := "#!/bin/sh\necho \"$@\" >> \"$HOME/calls\"\ncase \"$1\" in\n print) exit 113 ;;\n bootstrap|bootout) exit 0 ;;\nesac\nexit 1\n"
	if err := os.WriteFile(filepath.Join(bin, "launchctl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	if err := installService(root, filepath.Join(root, "bin", "devez")); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatalf("auto-loaded agent was left at %s: %v", old, err)
	}
	newPath, _ := plistPath()
	if _, err := os.Stat(newPath); err != nil {
		t.Fatalf("manual agent missing: %v", err)
	}
	calls, err := os.ReadFile(filepath.Join(home, "calls"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(calls), "bootstrap gui/") || !strings.Contains(string(calls), newPath) {
		t.Fatalf("new agent was not bootstrapped: %s", calls)
	}
}

func TestUninstallServiceRemovesManualAndOldLoginAgents(t *testing.T) {
	home := t.TempDir()
	root := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("DEVEZ_HOME", root)
	newPath, _ := plistPath()
	old, _ := autoLoadedPlistPaths()
	for _, path := range append([]string{newPath}, old...) {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte("test"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	bin := t.TempDir()
	if err := os.WriteFile(filepath.Join(bin, "launchctl"), []byte("#!/bin/sh\nexit 113\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	if err := uninstallService(); err != nil {
		t.Fatal(err)
	}
	for _, path := range append([]string{newPath}, old...) {
		if _, err := os.Stat(path); !os.IsNotExist(err) {
			t.Fatalf("agent remains at %s: %v", path, err)
		}
	}
}

func TestAgentMigrationKeepsInstalledBinary(t *testing.T) {
	home := t.TempDir()
	root := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("DEVEZ_HOME", root)
	installed := filepath.Join(root, "bin", "devez")
	if err := os.MkdirAll(filepath.Dir(installed), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(installed, []byte("custom CLI"), 0o755); err != nil {
		t.Fatal(err)
	}
	old := filepath.Join(home, "Library", "LaunchAgents", launchLabel+".plist")
	if err := os.MkdirAll(filepath.Dir(old), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(old, []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}
	bin := t.TempDir()
	script := "#!/bin/sh\ncase \"$1\" in\n print) exit 113 ;;\n bootstrap|bootout) exit 0 ;;\nesac\nexit 1\n"
	if err := os.WriteFile(filepath.Join(bin, "launchctl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	cmd := NewRootCommand()
	cmd.SetArgs([]string{"install", "--migrate-agent-only"})
	if err := cmd.Execute(); err != nil {
		t.Fatal(err)
	}
	if contents, err := os.ReadFile(installed); err != nil || string(contents) != "custom CLI" {
		t.Fatalf("installed CLI was replaced: %q, %v", contents, err)
	}
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatalf("old login agent remains: %v", err)
	}
	newPath, _ := plistPath()
	if _, err := os.Stat(newPath); err != nil {
		t.Fatalf("manual agent missing: %v", err)
	}
}

func TestRestartStartsAnAgentUnloadedByAppQuit(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	root := filepath.Join(home, "Library", "Application Support", "DevEz")
	if err := os.MkdirAll(filepath.Join(root, "bin"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "bin", "devez"), []byte("#!/bin/sh\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	agents := filepath.Join(home, "Library", "LaunchAgents")
	if err := os.MkdirAll(agents, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(agents, launchLabel+".plist"), []byte(""), 0o644); err != nil {
		t.Fatal(err)
	}
	bin := t.TempDir()
	script := "#!/bin/sh\ncase \"$1\" in\n print) exit 113 ;;\n bootstrap) touch \"$HOME/started\" ;;\n bootout) exit 0 ;;\n *) exit 114 ;;\nesac\n"
	if err := os.WriteFile(filepath.Join(bin, "launchctl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	if err := restartService(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(home, "started")); err != nil {
		t.Fatalf("unloaded agent was not bootstrapped: %v", err)
	}
	if _, err := os.Stat(filepath.Join(agents, launchLabel+".plist")); !os.IsNotExist(err) {
		t.Fatalf("old login agent remains: %v", err)
	}
}

func TestStopDaemonUnloadsDevEzAndLegacyAgents(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	bin := t.TempDir()
	script := "#!/bin/sh\ncase \"$1\" in\n bootout) printf '%s\\n' \"$2\" >> \"$HOME/bootouts\" ;;\n print) exit 113 ;;\nesac\n"
	if err := os.WriteFile(filepath.Join(bin, "launchctl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	if err := stopDaemon(); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(filepath.Join(home, "bootouts"))
	if err != nil {
		t.Fatal(err)
	}
	for _, label := range []string{launchLabel, legacyLaunchLabel} {
		if !strings.Contains(string(data), "/"+label) {
			t.Fatalf("did not unload %s: %s", label, data)
		}
	}
}

// The command line reaches the shell of `do shell script` intact, whatever the paths contain.
func TestAdministratorScriptQuoting(t *testing.T) {
	exe := "/Users/o'brien/Library/Application Support/Flock/bin/flock"
	args := administratorScript("prompt", exe, "privileged-setup", "--ca", `/a "b" $HOME \ c`)
	if len(args) != 8 || args[7] != "prompt" {
		t.Fatalf("args %q", args)
	}
	command := strings.TrimSuffix(args[6], " 2>&1")
	out, err := exec.Command("/bin/sh", "-c", "for a in "+command+"; do printf '%s\\n' \"$a\"; done").Output()
	if err != nil {
		t.Fatal(err)
	}
	want := []string{exe, "privileged-setup", "--ca", `/a "b" $HOME \ c`}
	if got := strings.Split(strings.TrimSuffix(string(out), "\n"), "\n"); !slices.Equal(got, want) {
		t.Fatalf("shell saw %q, want %q", got, want)
	}
}

// Uninstall removes only the Flock app, not another app that happens to be called Flock.app.
func TestInstalledAppsChecksTheBundleID(t *testing.T) {
	dir := t.TempDir()
	devez, other := filepath.Join(dir, "a", "DevEz.app"), filepath.Join(dir, "b", "DevEz.app")
	for app, id := range map[string]string{devez: "com.devez.app", other: "com.example.devez"} {
		if err := os.MkdirAll(filepath.Join(app, "Contents"), 0o755); err != nil {
			t.Fatal(err)
		}
		plist := "<dict><key>CFBundleIdentifier</key><string>" + id + "</string></dict>"
		if err := os.WriteFile(filepath.Join(app, "Contents", "Info.plist"), []byte(plist), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	locations := appLocations
	appLocations = func() []string { return []string{devez, other, filepath.Join(dir, "missing", "DevEz.app")} }
	t.Cleanup(func() { appLocations = locations })

	if got := installedApps(); !slices.Equal(got, []string{devez}) {
		t.Fatalf("installedApps() = %v, want DevEz.app", got)
	}
}

func TestAppLocationsIncludeInstalledDevEz(t *testing.T) {
	if !slices.Contains(appLocations(), "/Applications/DevEz.app") {
		t.Fatal("/Applications/DevEz.app is not an uninstall candidate")
	}
}

func TestAppDirsStayInTheAppsOwnLibraryFolders(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	for _, dir := range appDirs() {
		if !strings.HasPrefix(dir, filepath.Join(home, "Library")+"/") || !strings.Contains(dir, appBundleID) {
			t.Fatalf("appDirs() has %s", dir)
		}
	}
}

// The daemon finds the same commands as a terminal: Flock's shims, then global npm packages.
func TestLaunchdPathMatchesTheShellPath(t *testing.T) {
	got := strings.Split(launchdPath("/f"), ":")
	if !slices.Equal(got[:2], []string{"/f/bin", "/f/node-global/current/bin"}) || !slices.Contains(got, "/usr/bin") {
		t.Fatalf("PATH %v", got)
	}
}

// With $ZDOTDIR set, the PATH line goes to the .zshrc zsh reads there, and uninstalling takes it
// out again.
func TestShellProfileFollowsZDOTDIR(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	zdotdir := filepath.Join(home, "zsh")
	if err := os.Mkdir(zdotdir, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("ZDOTDIR", zdotdir)

	zshrc := filepath.Join(zdotdir, ".zshrc")
	before := "export EDITOR=vim\n"
	if err := os.WriteFile(zshrc, []byte(before), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := addToShellPath("/f/bin", "/f/node-global/current/bin"); err != nil {
		t.Fatal(err)
	}
	if err := addToShellPath("/f/bin"); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(zshrc)
	if strings.Count(string(data), profileMarker) != 1 || !strings.Contains(string(data), `export PATH="/f/bin":"$PATH"`) {
		t.Fatalf("$ZDOTDIR/.zshrc after install:\n%s", data)
	}
	if _, err := os.Stat(filepath.Join(home, ".zshrc")); !os.IsNotExist(err) {
		t.Fatalf("~/.zshrc: %v", err)
	}

	removed, err := removeFromShellProfiles()
	if err != nil || !removed {
		t.Fatalf("removed %v, err %v", removed, err)
	}
	data, _ = os.ReadFile(zshrc)
	if string(data) != before {
		t.Fatalf("$ZDOTDIR/.zshrc after uninstall:\n%q\nwant\n%q", data, before)
	}
	if info, _ := os.Stat(zshrc); info.Mode().Perm() != 0o600 {
		t.Fatalf("permissions changed to %v", info.Mode().Perm())
	}
}

// A relative $ZDOTDIR is ignored, and the PATH line goes to ~/.zshrc.
func TestShellProfileIgnoresRelativeZDOTDIR(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("ZDOTDIR", "zdot")

	if err := addToShellPath("/f/bin"); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(filepath.Join(home, ".zshrc"))
	if !strings.Contains(string(data), profileMarker) {
		t.Fatalf("~/.zshrc after install:\n%s", data)
	}
}

// Uninstalling with $ZDOTDIR set also cleans ~/.zshrc, where Flock wrote before it followed
// ZDOTDIR.
func TestShellProfileZDOTDIRRemovesLegacyLine(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("ZDOTDIR", "")

	zshrc := filepath.Join(home, ".zshrc")
	before := "export EDITOR=vim\n"
	if err := os.WriteFile(zshrc, []byte(before), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := addToShellPath("/f/bin"); err != nil {
		t.Fatal(err)
	}
	// The directory has to exist, or the profile falls back to ~/.zshrc and
	// the legacy path is never looked at as such.
	zdotdir := filepath.Join(home, "zsh")
	if err := os.Mkdir(zdotdir, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("ZDOTDIR", zdotdir)

	removed, err := removeFromShellProfiles()
	if err != nil || !removed {
		t.Fatalf("removed %v, err %v", removed, err)
	}
	if data, _ := os.ReadFile(zshrc); string(data) != before {
		t.Fatalf("~/.zshrc after uninstall:\n%q\nwant\n%q", data, before)
	}
}
