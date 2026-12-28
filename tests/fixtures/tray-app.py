"""An app in the system tray, with a menu: a StatusNotifierItem and its com.canonical.dbusmenu, as Qt and Electron send them.

tray-app.py LOG ID TITLE [menu-only]: every use of the icon or its menu is a line in LOG. It leaves when LOG.quit exists.
"""
import os
from pathlib import Path
import sys

from gi.repository import Gio, GLib

log, name, title = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
only_menu = sys.argv[4:] == ["menu-only"]
ITEM = """<node><interface name="org.kde.StatusNotifierItem">
<property name="Category" type="s" access="read"/><property name="Id" type="s" access="read"/><property name="Title" type="s" access="read"/>
<property name="Status" type="s" access="read"/><property name="IconName" type="s" access="read"/><property name="ItemIsMenu" type="b" access="read"/>
<property name="Menu" type="o" access="read"/>
<method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
<method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
<method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
<method name="Scroll"><arg type="i" direction="in"/><arg type="s" direction="in"/></method>
</interface></node>"""
MENU = """<node><interface name="com.canonical.dbusmenu">
<property name="Version" type="u" access="read"/><property name="Status" type="s" access="read"/>
<property name="TextDirection" type="s" access="read"/><property name="IconThemePath" type="as" access="read"/>
<method name="GetLayout"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="as" direction="in"/><arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/></method>
<method name="GetGroupProperties"><arg type="ai" direction="in"/><arg type="as" direction="in"/><arg type="a(ia{sv})" direction="out"/></method>
<method name="Event"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/><arg type="u" direction="in"/></method>
<method name="AboutToShow"><arg type="i" direction="in"/><arg type="b" direction="out"/></method>
<signal name="LayoutUpdated"><arg type="u"/><arg type="i"/></signal>
</interface></node>"""
B, S, I = (lambda kind: lambda value: GLib.Variant(kind, value))("b"), lambda v: GLib.Variant("s", v), lambda v: GLib.Variant("i", v)
state = {"background": 1}


def tree():
    line = {"type": S("separator")}
    return [(1, {"label": S(f"_Open {title}")}, []), (2, line, []),
            (3, {"label": S("Start in the _background"), "toggle-type": S("checkmark"), "toggle-state": I(state["background"])}, []),
            (4, {"label": S("Status"), "children-display": S("submenu")}, [
                (41, {"label": S("Active"), "toggle-type": S("radio"), "toggle-state": I(1)}, []),
                (42, {"label": S("Away"), "toggle-type": S("radio"), "toggle-state": I(0)}, [])]),
            (5, {"label": S("Check for updates"), "enabled": B(False)}, []), (6, line, []), (7, {"label": S("Quit")}, [])]


def packed(entry):
    number, words, below = entry
    return GLib.Variant("(ia{sv}av)", (number, words, [packed(child) for child in below]))


def find(number, entries):
    for entry in entries:
        if entry[0] == number:
            return entry
        below = find(number, entry[2])
        if below:
            return below
    return None


def write(line):
    with log.open("a") as out:
        out.write(line + "\n")


def asked(bus, _sender, path, _interface, method, given, call):
    args = given.unpack()
    if method == "GetLayout":
        entry = (0, {"children-display": S("submenu")}, tree()) if args[0] == 0 else find(args[0], tree())
        call.return_value(GLib.Variant.new_tuple(GLib.Variant("u", 1), packed(entry)))
    elif method == "GetGroupProperties":
        call.return_value(GLib.Variant("(a(ia{sv}))", ([(n, find(n, tree())[1]) for n in args[0] if n and find(n, tree())],)))
    elif method == "AboutToShow":
        call.return_value(GLib.Variant("(b)", (False,)))
    else:
        write(f"{method} {args[0]} {args[1]}" if method == "Event" else method)
        if method == "Event" and args[:2] == (3, "clicked"):
            state["background"] ^= 1
            bus.emit_signal(None, path, "com.canonical.dbusmenu", "LayoutUpdated", GLib.Variant("(ui)", (2, 0)))
        call.return_value(None)


def told(_bus, _sender, _path, _interface, wanted):
    return {"Category": S("ApplicationStatus"), "Id": S(name), "Title": S(title), "IconName": S("dialog-information"), "ItemIsMenu": B(only_menu),
            "Menu": GLib.Variant("o", "/Menu"), "Version": GLib.Variant("u", 3), "TextDirection": S("ltr"),
            "IconThemePath": GLib.Variant("as", []), "Status": S("normal" if _path == "/Menu" else "Active")}[wanted]


bus = Gio.bus_get_sync(Gio.BusType.SESSION)
loop = GLib.MainLoop()
for xml, path in ((ITEM, "/StatusNotifierItem"), (MENU, "/Menu")):
    bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0], asked, told, None)
own = f"org.kde.StatusNotifierItem-{os.getpid()}-1"
Gio.bus_own_name_on_connection(bus, own, 0, None, None)
Gio.bus_watch_name(Gio.BusType.SESSION, "org.kde.StatusNotifierWatcher", 0, lambda *_: bus.call(
    "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem",
    GLib.Variant("(s)", (own,)), None, 0, 2000, None, lambda *_: write("registered")), None)
GLib.timeout_add(200, lambda: loop.quit() if log.with_suffix(".quit").exists() else True)
loop.run()
