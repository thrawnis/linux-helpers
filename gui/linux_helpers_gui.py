#!/usr/bin/env python3
"""Desktop front end. All real work is done by the linux-helpers script."""
import os
import shutil
import subprocess
import sys
import threading
from pathlib import Path

try:
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    from gi.repository import Gdk, Gio, GLib, Gtk, Pango
except (ImportError, ValueError):
    sys.exit("The GUI needs PyGObject and GTK 3. Debian/Mint: sudo apt install python3-gi gir1.2-gtk-3.0\n"
             "Arch: sudo pacman -S python-gobject gtk3")

SCRIPT = str(Path(__file__).resolve().parent.parent / "linux-helpers")
ICON = os.path.join(os.path.dirname(os.path.abspath(__file__)), "icon.svg")
PROFILE = Path.home() / ".config/linux-helpers/profile"
HINT = "Point at an item to see what it does."

STYLE = b"""
button.revert { padding: 0 6px; min-height: 0; min-width: 0; }
.about { background: #e3f2fd; border: 1px solid #1565c0; border-left-width: 6px;
         border-radius: 6px; padding: 10px 14px; }
.about label { color: #0d2c54; font-size: 115%; }
.result { border-radius: 12px; padding: 24px 40px; border: 3px solid; }
.result label.big { font-size: 34px; font-weight: bold; }
.result.good { background: #e8f5e9; border-color: #2e7d32; }
.result.good label { color: #1b5e20; }
.result.bad { background: #ffebee; border-color: #c62828; }
.result.bad label { color: #b71c1c; }
.result.neutral { background: #eceff1; border-color: #546e7a; }
.result.neutral label { color: #263238; }
"""


def outcome(code, states, dry):
    """What to announce after a run: (style, headline, detail)."""
    failed = sum(s in ("FAILED", "interrupted") for s in states.values())
    skipped = sum(s == "skipped" for s in states.values())
    done = sum(s == "completed" for s in states.values())
    if code in (126, 127) and not states:
        return "neutral", "Cancelled", "Nothing was run. The password was not accepted."
    if failed or code != 0:
        detail = f"{failed} step(s) failed. " if failed else ""
        return "bad", "Error", detail + "See the log below for details."
    if dry:
        return "neutral", "Preview complete", "Nothing was changed."
    skip_text = f"{skipped} step(s) skipped; press Logs to see why." if skipped else ""
    if not done:
        return "neutral", "Nothing changed", skip_text
    return "good", "Successful!", skip_text


def query():
    out = subprocess.run([SCRIPT, "--porcelain"], capture_output=True, text=True, check=True).stdout
    system, tasks, tools = None, [], []
    for line in out.splitlines():
        kind, *fields = line.split("\t")
        if kind == "SYSTEM":
            system = dict(zip(("name", "family", "desktop"), fields))
        elif kind == "TASK":
            tasks.append(dict(zip(("id", "category", "title", "bulk", "why", "state", "about", "revert"), fields)))
        elif kind == "TOOL":
            tools.append(dict(zip(("id", "title", "root", "why", "about"), fields)))
    return system, tasks, tools


def latest_log():
    """The newest log file, wherever the utility was able to write it."""
    dirs = (os.environ.get("LH_LOG_DIR") or os.path.dirname(SCRIPT),
            Path.home() / ".local/state/linux-helpers")
    logs = [p for d in dirs for p in Path(d).glob("linux-helpers-*.log")]
    return str(max(logs, key=lambda p: p.stat().st_mtime)) if logs else None


def default_size():
    """Roomy, but never larger than the screen's usable area."""
    display = Gdk.Display.get_default()
    monitor = display.get_primary_monitor() or display.get_monitor(0)
    area = monitor.get_workarea()
    return min(1000, area.width - 40), min(1100, area.height - 60)


class Window(Gtk.Window):
    def __init__(self):
        super().__init__(title="Linux Helpers")
        self.set_default_size(*default_size())
        try:
            self.set_icon_from_file(ICON)
        except GLib.Error:
            pass  # no SVG support: keep the desktop's generic icon
        self.system, self.tasks, tools = query()
        self.checks = {}
        self.ticks = {}  # the ✓ column, left of each checkbox
        self.proc = None
        self.reverting = False
        self.undos = {}
        self.log_file = None
        self.about = Gtk.Label(label=HINT, xalign=0, yalign=0, wrap=True, lines=3,
                               max_width_chars=80, ellipsize=Pango.EllipsizeMode.END)
        self.about.set_size_request(-1, 66)  # room for three lines, so nothing jumps
        self.about_box = Gtk.Box()
        self.about_box.get_style_context().add_class("about")
        self.about_box.pack_start(self.about, True, True, 0)
        self.about_box.set_opacity(0)  # appears when an item is pointed at

        css = Gtk.CssProvider()
        css.load_from_data(STYLE)
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, margin=12)
        self.add(root)
        header = Gtk.Label(xalign=0)
        header.set_markup("<b>{}</b>  ·  desktop: {}".format(
            GLib.markup_escape_text(self.system["name"]), GLib.markup_escape_text(self.system["desktop"])))
        root.pack_start(header, False, False, 0)
        legend = Gtk.Label(xalign=0)
        legend.set_markup('<span foreground="#2e7d32">✓</span>  already set up')
        root.pack_start(legend, False, False, 0)

        frame = Gtk.Frame(label="Tools (run straight away)")
        flow = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, max_children_per_line=5,
                           column_spacing=6, row_spacing=6, margin=8)
        self.tool_buttons = []
        for tool in tools:
            button = Gtk.Button(label=tool["title"])
            button.set_sensitive(not tool["why"])
            button.set_tooltip_text(tool["why"] or None)
            button.connect("clicked", self.run_tool, tool)
            self.explain(button, tool["title"], tool["about"])
            flow.add(button)
            if not tool["why"]:
                self.tool_buttons.append(button)
        frame.add(flow)
        root.pack_start(frame, False, False, 0)

        bar = self.bar = Gtk.Box(spacing=6)
        # pack_end fills from the right, so Load goes in first
        for label, handler, pack in (("Select all", lambda *_: self.set_all(True), bar.pack_start),
                                     ("Select none", lambda *_: self.set_all(False), bar.pack_start),
                                     ("Load selection", self.load, bar.pack_end),
                                     ("Save selection", self.save, bar.pack_end)):
            button = Gtk.Button(label=label)
            button.connect("clicked", handler)
            pack(button, False, False, 0)
        root.pack_start(bar, False, False, 0)

        listing = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2, margin=8)
        category = None
        for task in self.tasks:
            if task["category"] != category:
                category = task["category"]
                label = Gtk.Label(xalign=0, margin_top=8)
                label.set_markup("<b>{}</b>".format(GLib.markup_escape_text(category)))
                listing.pack_start(label, False, False, 0)
            check = Gtk.CheckButton()
            check.add(Gtk.Label(xalign=0))
            check.set_sensitive(not task["why"])
            row = Gtk.Box(spacing=4)
            tick = Gtk.Label(width_chars=2)  # keeps its width when empty, so boxes line up
            row.pack_start(tick, False, False, 0)
            row.pack_start(check, False, False, 0)
            undo = Gtk.Button.new_from_icon_name("edit-undo-symbolic", Gtk.IconSize.MENU)
            undo.set_relief(Gtk.ReliefStyle.NONE)
            undo.get_style_context().add_class("revert")
            undo.set_tooltip_text("Revert to default")
            undo.connect("clicked", self.ask_revert, task)
            undo.set_no_show_all(True)  # shown only when a revert is safe
            row.pack_start(undo, False, False, 0)
            self.undos[task["id"]] = undo
            hover = Gtk.EventBox()  # so greyed-out rows explain themselves too
            hover.add(row)
            listing.pack_start(hover, False, False, 0)
            self.explain(hover, task["title"], task["about"])
            self.explain(check, task["title"], task["about"], leaves=False)
            self.checks[task["id"]] = check
            self.ticks[task["id"]] = tick
            self.mark(task)
        scroll = Gtk.ScrolledWindow(shadow_type=Gtk.ShadowType.IN)
        scroll.add(listing)

        self.log = Gtk.TextView(editable=False, cursor_visible=False, wrap_mode=Gtk.WrapMode.WORD_CHAR)
        self.log.override_font(Pango.FontDescription("monospace 9"))
        log_scroll = Gtk.ScrolledWindow(shadow_type=Gtk.ShadowType.IN)
        log_scroll.add(self.log)

        # The result is announced in a card floating over the selections.
        self.selections = scroll
        overlay = Gtk.Overlay()
        overlay.add(scroll)
        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10,
                            halign=Gtk.Align.CENTER, valign=Gtk.Align.CENTER)
        self.card.get_style_context().add_class("result")
        self.headline = Gtk.Label()
        self.headline.get_style_context().add_class("big")
        self.detail = Gtk.Label(wrap=True, max_width_chars=44, justify=Gtk.Justification.CENTER)
        close = Gtk.Button(label="OK", halign=Gtk.Align.CENTER)
        close.connect("clicked", lambda *_: self.card.hide())
        for widget in (self.headline, self.detail, close):
            widget.show()
            self.card.add(widget)
        self.card.set_no_show_all(True)
        overlay.add_overlay(self.card)

        pane = Gtk.Paned(orientation=Gtk.Orientation.VERTICAL)
        pane.pack1(overlay, True, False)
        pane.pack2(log_scroll, False, False)
        log_scroll.set_size_request(-1, 160)  # the list gets the rest
        # Hidden until something goes wrong; the Logs button opens the file.
        self.log.show()
        log_scroll.set_no_show_all(True)
        self.log_pane = log_scroll
        root.pack_start(pane, True, True, 0)
        root.pack_start(self.about_box, False, False, 0)

        bottom = Gtk.Box(spacing=8)
        self.dry = Gtk.CheckButton(label="Dry run (show changes only)")
        self.run_button = Gtk.Button(label="Run selected")
        self.run_button.get_style_context().add_class("suggested-action")
        self.run_button.connect("clicked", self.run)
        for check in self.checks.values():
            check.connect("toggled", self.count_selected)
        self.count_selected()
        logs = Gtk.Button(label="Logs")
        logs.set_tooltip_text("Open the latest log file in your text editor")
        logs.connect("clicked", self.show_logs)
        self.status = Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.END)
        bottom.pack_start(self.dry, False, False, 0)
        bottom.pack_start(logs, False, False, 0)
        bottom.pack_start(self.status, True, True, 0)
        bottom.pack_end(self.run_button, False, False, 0)
        root.pack_start(bottom, False, False, 0)
        self.connect("delete-event", self.on_close)
        update = os.environ.get("LH_UPDATE_MSG", "")
        if update:
            # The list of changes is in the log; the window only says it happened.
            self.say("Updated to the latest version." if update.startswith("Updated ")
                     else update.splitlines()[0])

    def explain(self, widget, title, text, leaves=True):
        """Show the description panel on mouse-over or keyboard focus only."""
        def show(*_):
            self.about.set_markup(f"<b>{GLib.markup_escape_text(title)}</b>\n"
                                  f"{GLib.markup_escape_text(text)}")
            # Faded rather than hidden, so the list does not jump about.
            self.about_box.set_opacity(1)
            return False

        def hide(_widget, event):
            # Moving onto a child of the same row is not leaving it.
            if getattr(event, "detail", None) != Gdk.NotifyType.INFERIOR:
                self.about_box.set_opacity(0)
            return False
        widget.add_events(Gdk.EventMask.ENTER_NOTIFY_MASK)
        widget.connect("enter-notify-event", show)
        widget.connect("focus-in-event", show)
        widget.connect("focus-out-event", hide)
        if leaves:
            widget.add_events(Gdk.EventMask.LEAVE_NOTIFY_MASK)
            widget.connect("leave-notify-event", hide)

    def mark(self, task):
        """Label a checkbox, with a tick if that step is already in place."""
        check = self.checks[task["id"]]
        text = GLib.markup_escape_text(task["title"] + (f"  ({task['why']})" if task["why"] else ""))
        done = task.get("state") == "done"
        check.get_child().set_markup(text)
        tick = self.ticks[task["id"]]
        tick.set_markup('<span foreground="#2e7d32"><b>✓</b></span>' if done else "")
        self.undos[task["id"]].set_visible(task.get("revert") == "1")
        for widget in (tick, check):
            widget.set_tooltip_text("Already set up" if done else None)

    def refresh(self):
        """Re-check in the background, so the window stays responsive."""
        def work():
            try:
                tasks = query()[1]
            except (OSError, subprocess.CalledProcessError):
                return
            GLib.idle_add(lambda: [self.mark(t) for t in tasks if t["id"] in self.checks] and False)
        threading.Thread(target=work, daemon=True).start()

    def selected(self):
        return [i for i, c in self.checks.items() if c.get_active() and c.get_sensitive()]

    def count_selected(self, *_):
        self.run_button.set_label(f"Run selected ({len(self.selected())})")

    def set_all(self, state):
        for task in self.tasks:
            check = self.checks[task["id"]]
            if not task["why"]:
                check.set_active(state and task["bulk"] == "1")

    def save(self, *_):
        PROFILE.parent.mkdir(parents=True, exist_ok=True)
        PROFILE.write_text("".join(i + "\n" for i in self.selected()))
        self.say(f"Saved selection to {PROFILE}")

    def load(self, *_):
        if not PROFILE.exists():
            self.say(f"No saved selection at {PROFILE}")
            return
        wanted = set(PROFILE.read_text().split())
        for ident, check in self.checks.items():
            check.set_active(ident in wanted and check.get_sensitive())
        self.say(f"Loaded {PROFILE}")

    def say(self, message):
        self.status.set_text(message)
        self.append(message + "\n")

    def show_logs(self, *_):
        path = self.log_file or latest_log()
        if path:
            self.open_log(path)
        else:
            self.say("No log yet: run something first.")

    def append(self, text):
        if text.startswith("==> "):
            self.status.set_text("Working: " + text[4:].strip())
        buf = self.log.get_buffer()
        buf.insert(buf.get_end_iter(), text)
        self.log.scroll_to_mark(buf.create_mark(None, buf.get_end_iter(), False), 0, False, 0, 0)

    def command(self, ids, dry, needs_root=True, revert=False):
        env = ["LH_GUI=1", f"LH_DESKTOP={self.system['desktop']}"]
        cmd = ["env", *env, SCRIPT, "--revert" if revert else "--run", ",".join(ids)]
        if dry:
            return cmd + ["--dry-run"]
        if needs_root and os.geteuid() != 0:
            if not shutil.which("pkexec"):
                return None
            cmd.insert(0, "pkexec")  # one graphical password prompt for the run
        return cmd

    def set_busy(self, busy):
        for widget in [self.run_button, self.dry, self.bar, self.selections, *self.tool_buttons]:
            widget.set_sensitive(not busy)
        self.selections.set_opacity(0.4 if busy else 1.0)

    def announce(self, style, headline, detail):
        context = self.card.get_style_context()
        for name in ("good", "bad", "neutral"):
            context.remove_class(name)
        context.add_class(style)
        self.headline.set_text(headline)
        self.detail.set_text(detail)
        self.detail.set_visible(bool(detail))
        self.card.show()

    def run(self, *_):
        ids = self.selected()
        if not ids:
            self.say("Nothing selected.")
            return
        self.start(ids)

    def ask_revert(self, _button, task):
        dialog = Gtk.MessageDialog(transient_for=self, modal=True,
                                   message_type=Gtk.MessageType.QUESTION,
                                   text="Revert to default?")
        dialog.format_secondary_text(f"{task['title']}\n\nThis puts the setting back to your distro's default.")
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Revert", Gtk.ResponseType.ACCEPT)
        dialog.set_default_response(Gtk.ResponseType.CANCEL)
        dialog.connect("response", self.on_revert_answer, task["id"])
        dialog.show()

    def on_revert_answer(self, dialog, response, ident):
        dialog.destroy()
        if response == Gtk.ResponseType.ACCEPT:
            self.start([ident], revert=True)

    def run_tool(self, _button, tool):
        self.start([tool["id"]], tool["root"] == "1")

    def start(self, ids, needs_root=True, revert=False):
        cmd = self.command(ids, self.dry.get_active(), needs_root, revert)
        if cmd is None:
            self.say("pkexec (polkit) is missing. Run ./linux-helpers in a terminal instead.")
            return
        self.set_busy(True)
        self.card.hide()
        self.states = {}
        self.log_file = None
        self.restart = None
        self.quiet = ids == ["power-settings"]  # its window opening says enough
        self.dry_run = self.dry.get_active()  # a preview must not untick anything
        self.reverting = revert
        self.log.get_buffer().set_text("")
        self.status.set_text("Working...")
        # The network shares tool reports into the log, so it needs to be seen.
        self.log_pane.set_visible(ids == ["shares"])
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, text=True, bufsize=1, errors="replace")
        threading.Thread(target=self.reader, args=(self.proc,), daemon=True).start()

    def reader(self, proc):
        for line in proc.stdout:
            if line.startswith("\x1eRESULT\t"):
                _, ident, state = line.rstrip("\n").split("\t", 2)
                GLib.idle_add(self.result, ident, state)
            elif line.startswith("\x1eREBOOT\t"):
                self.restart = line.rstrip("\n").split("\t", 1)[1].strip()
            elif line.startswith("\x1eASK\t"):
                _, kind, prompt, default = line.rstrip("\n").split("\t", 3)
                GLib.idle_add(self.prompt, proc, kind, prompt, default)
            else:
                if line.startswith("Log file: "):
                    self.log_file = line[len("Log file: "):].rstrip("\n")
                GLib.idle_add(self.append, line)
        GLib.idle_add(self.finished, proc.wait())

    def result(self, ident, state):
        """Untick what worked, so only the rest is left to retry."""
        self.states[ident] = state
        if state == "completed" and not (self.dry_run or self.reverting) and ident in self.checks:
            self.checks[ident].set_active(False)

    def finished(self, code):
        if code in (126, 127):
            self.say("Authorization was cancelled or failed.")
        self.proc = None
        self.set_busy(False)
        style, headline, detail = outcome(code, self.states, self.dry_run)
        if style == "bad":
            self.log_pane.show()
        if code not in (126, 127):
            self.status.set_text("")
        if not (self.quiet and style == "good"):
            self.announce(style, headline, detail)
        self.refresh()
        if self.restart:
            self.offer_reboot(self.restart)

    def offer_reboot(self, reason):
        dialog = Gtk.MessageDialog(transient_for=self, modal=True,
                                   message_type=Gtk.MessageType.QUESTION,
                                   text="Restart now?")
        dialog.format_secondary_text(f"{reason}\nSave your work first.")
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Restart now", Gtk.ResponseType.ACCEPT)
        dialog.set_default_response(Gtk.ResponseType.CANCEL)
        dialog.set_keep_above(True)
        dialog.connect("response", self.on_reboot_answer)
        dialog.show()
        return False

    def on_reboot_answer(self, dialog, response):
        dialog.destroy()
        if response != Gtk.ResponseType.ACCEPT:
            return
        try:
            done = subprocess.run(["systemctl", "reboot"], capture_output=True, text=True)
            error = done.stderr.strip() if done.returncode else ""
        except OSError as failure:
            error = str(failure)
        if error:
            self.announce("bad", "Could not restart", error)

    def open_log(self, path):
        editor = Gio.AppInfo.get_default_for_type("text/plain", False)
        try:
            if editor and editor.launch([Gio.File.new_for_path(path)], None):
                return
        except GLib.Error:
            pass  # fall back to the desktop's generic opener
        try:
            subprocess.Popen(["xdg-open", path], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True)
        except OSError as error:
            self.say(f"Could not open the log: {error}")

    def prompt(self, proc, kind, prompt, default):
        dialog = Gtk.Dialog(title="Linux Helpers", transient_for=self, modal=True)
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL)
        if kind == "confirm":
            dialog.add_buttons("No", Gtk.ResponseType.NO, "Yes", Gtk.ResponseType.YES)
        else:
            dialog.add_buttons("OK", Gtk.ResponseType.OK)
            dialog.set_default_response(Gtk.ResponseType.OK)
        area = dialog.get_content_area()
        area.set_property("margin", 12)
        area.set_spacing(8)
        area.add(Gtk.Label(label=prompt, xalign=0, wrap=True))
        widget = None
        if kind == "suggest":
            widget = Gtk.Entry(activates_default=True, width_chars=50)
            flow = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, max_children_per_line=3,
                               column_spacing=6, row_spacing=6)
            for item in default.split("|"):
                label, _, value = item.partition("=")
                button = Gtk.Button(label=label, tooltip_text=value)
                button.connect("clicked", lambda _b, v=value: widget.set_text(v))
                flow.add(button)
            area.add(flow)
        elif kind in ("input", "password"):
            widget = Gtk.Entry(text=default, activates_default=True, visibility=kind == "input")
        elif kind == "choose":
            widget = Gtk.ComboBoxText()
            for option in default.split("|"):
                widget.append_text(option)
            widget.set_active(0)
        if widget:
            area.add(widget)
        dialog.show_all()
        response = dialog.run()
        answer = "\x18"  # cancelled
        if response == Gtk.ResponseType.YES:
            answer = "y"
        elif response == Gtk.ResponseType.NO:
            answer = "n"
        elif response == Gtk.ResponseType.OK:
            answer = widget.get_active_text() if kind == "choose" else widget.get_text()
        dialog.destroy()
        try:
            proc.stdin.write(answer.replace("\n", " ") + "\n")
            proc.stdin.flush()
        except (BrokenPipeError, ValueError):
            pass

    def on_close(self, *_):
        if self.proc:
            self.say("A run is in progress; wait for it to finish before closing.")
            return True
        Gtk.main_quit()
        return False


if __name__ == "__main__":
    GLib.set_prgname("linux-helpers")  # lets the panel match the menu entry's icon
    window = Window()
    window.show_all()
    Gtk.main()
