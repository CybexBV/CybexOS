# Cybex OS 1.0.46

Cybex OS has its own login screen. After you log out, or when a computer without disk encryption starts, it carries on from the boot screen: the logo stays where it was, with the lock screen's password field under it, your name, and Restart and Shut down at the bottom. There is no session picker any more, and it speaks Dutch when the computer does.

The screen no longer goes black for a few seconds after the boot logo. Your wallpaper appears as soon as the logo leaves, and the menubar fades in when it is ready.

Apps now follow the desktop's appearance. GTK and GNOME apps use your accent colour and the desktop's surfaces instead of blue, and Qt apps such as qBittorrent, VLC and KeePassXC take its colours, fonts and icons too. Qt apps you open from the launcher now follow dark mode. Text that asks for the standard GNOME font gets Adwaita Sans. A style you set yourself in gtk.css or qt6ct is left alone.

The Control Center keeps its height when you switch tabs, so Lock, Power and More stay under the pointer. The network, sound output and Bluetooth device in use are highlighted, and Wi-Fi networks and sound outputs can be chosen with the keyboard. A network you are joining says Connecting…, and Bluetooth's Pair, Connect and Disconnect look like the buttons they are.

Software Update's notifications show the Cybex OS icon instead of an empty square, and the buttons above a group of notifications stay readable in light mode.

Days and months appear in Dutch when the desktop is in Dutch, and the menubar's date reads "Wed 2 Dec" instead of "Wed 02".

When you point at the clock to show the indicators that are off, the ones that are on stay still instead of jumping aside.

Windows open and workspaces switch in about a third of a second, as quickly as the desktop's own panels, instead of taking more than half a second.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
