pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Panes"
import "../Popovers"

// One everyday job's picker, over Software: the apps Cybex OS has checked
// work with it, the others already on this computer, and, before anything
// happens, what choosing one does. Escape or a click outside closes it.
Item {
    id: root

    readonly property string roleId: Software.picker
    readonly property var role: Software.rolesById[roleId] || null
    readonly property var roleState: Software.roleStates[roleId] || ({})
    readonly property var rows: role ? Software.roleChoices(roleId) : []
    readonly property var others: role ? Helpers.otherApps(role, roleState) : []
    readonly property string effective: roleState.effective || ""
    readonly property var card: Software.roleCard(roleId)
    // An option ID, or "other:" and an installed app's desktop entry ID.
    property string selected: ""
    property bool picked: false
    // Stable or Nightly, for an app that has both; "" as it is.
    property string channel: ""
    readonly property var chosenRow: {
        const row = rows.find(entry => entry.option.id === selected);
        return row ? Helpers.channelRow(row, channel, Software.channelOf(row.option)) : null;
    }
    readonly property var chosenOther: selected.indexOf("other:") === 0
        ? others.find(row => "other:" + row.value === selected) || null : null
    readonly property string chosenName: chosenRow ? chosenRow.option.name : chosenOther ? chosenOther.label : ""
    readonly property bool chosenCurrent: chosenRow ? !chosenRow.replaces && Helpers.roleDesktops(chosenRow.option).includes(effective)
        : chosenOther !== null && chosenOther.value === effective
    readonly property bool chosenReady: chosenOther !== null || (chosenRow !== null && chosenRow.ready)

    function initial() {
        const current = Helpers.roleOptionFor(role, effective);
        if (current && rows.some(row => row.option.id === current.id))
            return current.id;
        if (others.some(row => row.value === effective))
            return "other:" + effective;
        return rows.length > 0 ? rows[0].option.id : "";
    }
    function pick(value) {
        selected = value;
        picked = true;
    }
    function joined(parts) { return parts.filter(part => part !== "").join(" "); }
    function message() {
        if (selected === "")
            return "";
        if (selected === "none") return chosenRow.option.summary;
        const noun = Software.roleWord(roleId, "noun");
        const carry = roleId === "browser"
            ? I18n.tr("Bookmarks and passwords stay where they are; most browsers offer to import them when they first start.")
            : roleId === "terminal" ? I18n.tr("Your shell and its settings come along unchanged.") : "";
        const keep = effective !== "none.desktop" && card.name !== "" && card.who !== "none" && card.who !== "switching"
            ? I18n.format("%1 stays installed, so you can switch back any time.", [card.name]) : "";
        if (chosenRow && chosenRow.replaces)
            return I18n.format(chosenRow.channel === "nightly"
                ? I18n.tr("Replaces Stable with %1: newest fixes first, less tested. It keeps your profile. Going back waits until Stable has caught up.")
                : I18n.tr("Replaces Nightly with %1. It keeps your profile, which opens only once Stable is as new as your Nightly."), [chosenName]);
        if (chosenCurrent)
            return joined([I18n.format("%1 is your %2.", [chosenName, noun]), carry]);
        if (chosenOther || (chosenRow && chosenRow.source === "installed"))
            return joined([I18n.format("Switches to %1 right away.", [chosenName]), keep, carry]);
        if (OsBase.arch && chosenRow && ["nixos", "vendor"].includes(chosenRow.source))
            return I18n.format("Downloads %1 now and switches to it after a restart.", [chosenName]);
        switch (chosenRow ? chosenRow.source : "") {
        case "web":
            return I18n.format("Email links open a new message in %1, in your web browser. Nothing to install.", [chosenName]);
        case "nixos": {
            const size = Helpers.size(chosenRow.option.downloadBytes);
            return joined([size !== ""
                ? I18n.format("Installs %1 (≈ %2, open source, ready to use), then switches to it. You confirm with your password; no restart.", [chosenName, size])
                : I18n.format("Installs %1 (open source, ready to use), then switches to it. You confirm with your password; no restart.", [chosenName]), keep]);
        }
        case "vendor":
            return joined([I18n.format("Downloads %1 from its maker, then switches to it. You confirm with your password; no restart.", [chosenName]), keep]);
        case "flathub":
            return joined([I18n.format("Installs %1 from Flathub for your account only, with no password and no restart. It runs in a sandbox and updates in the Updates tab.", [chosenName]), keep]);
        }
        return "";
    }
    function confirm() {
        if (chosenCurrent)
            return;
        if (chosenOther)
            Software.useOther(roleId, chosenOther.value);
        else if (chosenRow)
            Software.useDefault(roleId, chosenRow.option.id, channel);
    }

    onSelectedChanged: channel = ""
    onRoleIdChanged: {
        picked = false;
        channel = "";
        selected = role ? initial() : "";
        if (visible)
            list.contentY = 0;
    }
    // Status can arrive after the picker opens: select what is in use then.
    onEffectiveChanged: {
        if (role && !picked)
            selected = initial();
    }
    onRowsChanged: {
        if (role && !picked)
            selected = initial();
    }

    objectName: "softwareDefaultPicker"
    visible: role !== null
    focus: visible
    Accessible.role: Accessible.Dialog
    Accessible.name: I18n.format("Choose your %1", [Software.roleWord(roleId, "noun")])
    // The keyboard goes back to where it was when this opened.
    property Item before: null
    onVisibleChanged: {
        if (visible) {
            before = Window.activeFocusItem;
            forceActiveFocus();
        } else if (before && before.visible) {
            before.forceActiveFocus();
        }
    }
    Keys.onEscapePressed: Software.closePicker()

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onClicked: Software.closePicker()
    }

    FloatCard {
        id: sheet
        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.scaled(50)
        width: Math.min(parent.width - Theme.scaled(20), Theme.scaled(600))
        height: Math.min(parent.height - y - Theme.scaled(10), header.y + header.height + list.contentHeight + footer.height)
        radius: Theme.controlPanelRadius

        PanelHead {
            id: header
            objectName: "softwareDefaultPickerHead"
            x: Theme.scaled(10)
            y: Theme.scaled(10)
            width: parent.width - x * 2
            glyph: Helpers.ROLE_GLYPHS[root.roleId] || "apps"
            tint: "#3169d7"
            title: I18n.format("Choose your %1", [Software.roleWord(root.roleId, "noun")])
            detail: Software.roleWord(root.roleId, "use")
            detailLines: 3
            onClosed: Software.closePicker()
        }

        Flickable {
            id: list
            anchors.top: header.bottom
            anchors.bottom: footer.top
            width: parent.width
            contentHeight: options.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: options
                x: Theme.scaled(10)
                width: list.width - x * 2
                PaneGroup {
                    visible: root.rows.length > 0
                    Repeater {
                        model: root.rows
                        delegate: DefaultOption {
                            required property var modelData
                            row: modelData
                            selected: root.selected === modelData.option.id
                            current: Helpers.roleDesktops(modelData.option).includes(root.effective)
                            pick: !!root.roleState.system && Helpers.roleDesktops(modelData.option).includes(root.roleState.system)
                            channel: selected && root.chosenRow ? root.chosenRow.channel || "" : ""
                            onChosen: root.pick(modelData.option.id)
                            onConfirmed: root.confirm()
                            onChannelPicked: value => {
                                root.picked = true;
                                root.channel = value;
                            }
                        }
                    }
                }
                PaneCaption {
                    visible: root.others.length > 0
                    text: I18n.tr("Also on this computer")
                }
                PaneGroup {
                    visible: root.others.length > 0
                    Repeater {
                        model: root.others
                        delegate: DefaultOption {
                            required property var modelData
                            row: ({ other: modelData })
                            selected: root.selected === "other:" + modelData.value
                            current: modelData.value === root.effective
                            pick: modelData.value === root.roleState.system
                            onChosen: root.pick("other:" + modelData.value)
                            onConfirmed: root.confirm()
                        }
                    }
                }
                PaneCaption {
                    text: I18n.tr("Not among these?")
                    link: I18n.format("Find another %1", [Software.roleWord(root.roleId, "noun")])
                    onFollowed: {
                        const terms = Software.roleWord(root.roleId, "search");
                        Software.closePicker();
                        Software.search(terms);
                    }
                }
            }
        }

        Item {
            id: footer
            anchors.bottom: parent.bottom
            width: parent.width
            height: Math.max(note.implicitHeight, use.height) + Theme.scaled(20)
            Text {
                id: note
                objectName: "softwareDefaultPickerNote"
                x: Theme.scaled(15)
                width: use.x - x - Theme.scaled(12)
                anchors.verticalCenter: parent.verticalCenter
                text: root.message()
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
            SoftwareButton {
                id: use
                objectName: "softwareDefaultUse"
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(10)
                anchors.verticalCenter: parent.verticalCenter
                big: true
                leads: true
                enabled: root.selected !== "" && !root.chosenCurrent
                text: root.chosenCurrent ? I18n.tr("In use")
                    : root.selected === "none" ? I18n.tr("Apply")
                    : root.chosenReady ? I18n.format("Use %1", [root.chosenName]) : I18n.tr("Install and use")
                onTriggered: root.confirm()
            }
        }
    }
}
