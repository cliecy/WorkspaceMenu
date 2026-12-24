"""What the driver needs to know about a window manager. To add one, write a class with the same methods and put it in
MANAGERS; nothing else in the lab knows which one runs. Workspaces are "1" to "4" and "9", Option and the digit switch to them,
10 points (analyse.GAP) lie around and between tiled windows, and a window is placed by its window-server number."""
import os, pathlib, plistlib, shutil, subprocess, time

here = pathlib.Path(__file__).resolve().parent
home = pathlib.Path.home()


def run(*args, check=False, timeout=20):
    p = subprocess.run([str(a) for a in args], capture_output=True, text=True, timeout=timeout)
    if check and p.returncode:
        raise RuntimeError(f"{args} failed: {p.stdout}{p.stderr}")
    return p.stdout.strip()


class WorkspaceMenu:
    id = "local.cliecy.WorkspaceMenu"
    app = pathlib.Path("/Applications/WorkspaceMenu.app")
    cli = app / "Contents/Helpers/aerospace"

    def __init__(self):
        if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
            raise SystemExit("This replaces the installed window manager. It only runs on a GitHub-hosted runner.")

    def install(self, build):
        """`build` is an app bundle. Replaces the last one, allows it, and starts it once so it stores its first settings."""
        self.stop()
        shutil.rmtree(self.app, ignore_errors=True)
        run("ditto", build, self.app, check=True)
        run("bash", here / "setup-mac.sh", "allow", self.app, check=True)
        config = home / ".config/aerospace/aerospace.toml"
        config.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(here / "workspacemenu.toml", config)
        run("defaults", "delete", self.id)
        shutil.rmtree(home / "Library/Application Support/WorkspaceMenu", ignore_errors=True)
        self._launch()
        self.stop()
        # The setup window would cover the desktop.
        run("defaults", "write", self.id, "workspaceMenu.onboarded", "-bool", "true", check=True)
        run("defaults", "write", self.id, "workspaceMenu.setup.triedSwitching", "-bool", "true", check=True)
        self.settings = plistlib.loads(subprocess.run(["defaults", "export", self.id, "-"], capture_output=True).stdout)
        return run(self.cli, "--version")

    def start(self):
        """A fresh start with the same settings every time."""
        self.stop()
        subprocess.run(["defaults", "import", self.id, "-"], input=plistlib.dumps(self.settings), check=True)
        shutil.rmtree(home / "Library/Application Support/WorkspaceMenu", ignore_errors=True)
        self._launch()

    def _launch(self):
        run("open", self.app, check=True)
        for _ in range(60):
            if run(self.cli, "list-workspaces", "--focused"):
                time.sleep(1)
                return
            time.sleep(0.5)
        raise RuntimeError("The window manager did not answer within 30 s")

    def stop(self):
        # Killed rather than quit: quitting moves windows, and each run starts from the same settings anyway.
        run("killall", "-9", "WorkspaceMenu")
        time.sleep(0.5)

    def knows(self, window):
        return str(window) in run(self.cli, "list-windows", "--all", "--format", "%{window-id}").split()

    def place(self, window, workspace):
        run(self.cli, "move-node-to-workspace", "--window-id", window, workspace)  # Fails when it is there already

    def make_free(self, window):
        run(self.cli, "layout", "--window-id", window, "floating")

    def switch_command(self, workspace):
        return [str(self.cli), "workspace", str(workspace)]

    def focus_command(self, window):
        return [str(self.cli), "focus", "--window-id", str(window)]

    def current(self):
        return run(self.cli, "list-workspaces", "--focused")

    def describe(self):
        return run(self.cli, "list-windows", "--all", "--format", "%{window-id} %{workspace} %{app-name} %{window-layout}")


MANAGERS = {"workspacemenu": WorkspaceMenu}
