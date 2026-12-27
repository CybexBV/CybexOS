pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Ready, as the installer's last screen: the whole X lit, one very large
// line, and under it what the person chose and what the system check found.
// The optional extras stand under the line, which is lit from edge to edge.
// Each extra opens its Settings page and the guide steps aside; a tick shows
// what the live backends report as done. A still icon says how the check went.
//
// Each finding names where it is fixed, as Settings' Home does: Software
// Update for firmware, its Settings page for disk space, battery, sound and
// the clock. Drivers and the rest have no page of their own; Ask Cybex, the
// check's own action, takes those (2026-11-24 review: the only action
// was "Connect the assistant", and Ready had two filled buttons). Signed in,
// "Try a question" finishes the guide and opens Ask Cybex.
Item {
    id: root
    readonly property var labels: ({webapps: I18n.tr("Web apps"),
        fingerprint: I18n.tr("Fingerprint"), security: I18n.tr("Security keys"), backup: I18n.tr("Backups"),
        accounts: I18n.tr("Online accounts")})
    readonly property string colours: Settings.paletteMode === "wallpaper" ? I18n.tr("wallpaper colours")
        : Themes.current.value !== "" && !Themes.current.modified ? I18n.format("%1 theme", [Themes.current.label])
        : I18n.tr("your own accent")
    readonly property string textSize: Settings.textScale === "large" ? I18n.tr("Large text")
        : Settings.textScale === "larger" ? I18n.tr("Larger text") : I18n.tr("Default text")
    Component.onCompleted: { Backup.refresh(); Doctor.refreshIfStale(); if (!Themes.loaded) Themes.refresh(); }
    // The Settings page that fixes a finding; firmware goes to Software Update.
    readonly property var checkPages: ({storage: "storage", battery: "power", audio: "sound", time: "region"})
    function placeLabel(id) {
        switch (id) {
        case "firmware-updates": return I18n.tr("Software Update…");
        case "storage": return I18n.tr("Disk space…");
        case "battery": return I18n.tr("Power…");
        case "audio": return I18n.tr("Sound…");
        case "time": return I18n.tr("Region…");
        }
        // A finding no page fixes (a graphics driver, say) gets Ask Cybex on
        // its own row once it is signed in, rather than a blank row end
        // (2026-11-24 review, round 2).
        return Assistant.agentReady ? I18n.tr("Ask Cybex") : "";
    }
    function openPlace(id) {
        if (id === "firmware-updates") {
            Welcome.stepAside(false);
            Updates.show();
        } else if (root.checkPages[id] !== undefined) {
            Welcome.stepAside(false);
            Settings.showPanel(root.checkPages[id]);
        } else if (Assistant.agentReady && !Assistant.busy) {
            Welcome.stepAside(false);
            Assistant.checkSystem();
        }
    }
    Claim { active: root.visible; onClaimed: SystemSettings.security.acquire(); onReleased: SystemSettings.security.release() }
    Claim { active: root.visible; onClaimed: SystemSettings.accounts.acquire(); onReleased: SystemSettings.accounts.release() }

    // One of the person's choices, its look beside its name.
    component Recap: KioskFact {
        id: recap
        property string title: ""
        property string detail: ""
        property alias visual: visualSlot.data
        // Beside the narrow of the X, where the picture leaves the room.
        width: Kiosk.px(664)
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + title + ". " + detail // i18n: untranslated (separator)
        KioskText {
            id: recapTitle
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width - visualSlot.width - Kiosk.px(12))
            text: recap.title
            size: 19
            font.weight: Font.Medium
            elide: Text.ElideRight
            Accessible.ignored: true
        }
        Item {
            id: visualSlot
            anchors.left: recapTitle.right
            anchors.leftMargin: width > 0 ? Kiosk.px(12) : 0
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }
        KioskText {
            anchors.left: visualSlot.right
            anchors.leftMargin: Kiosk.px(12)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: recap.detail
            tone: "fog"
            elide: Text.ElideRight
            Accessible.ignored: true
        }
    }

    KioskArt { anchors.fill: parent; name: "done" }
    // Two findings and more need the room: the line above them gives way.
    readonly property bool full: check.shown.length > 1
    KioskHeading {
        id: heading
        x: Kiosk.px(56)
        y: Kiosk.px(root.full ? 108 : 114)
        width: Kiosk.px(590)
        text: I18n.format("All set,\n%1.", [Welcome.firstName])
        size: root.full ? 104 : 124
    }
    Column {
        x: Kiosk.px(56)
        anchors.top: heading.bottom
        anchors.topMargin: Kiosk.px(root.full ? 18 : 24)
        width: Kiosk.px(584)
        KioskText {
            width: parent.width
            text: Welcome.error !== "" ? Welcome.error
                : I18n.tr("Your choices are live. Find them all again in Settings.")
            size: 19
            tone: Welcome.error !== "" ? "amber" : "fog"
            wrapMode: Text.WordWrap
        }
        Item { width: 1; height: Kiosk.px(root.full ? 12 : 18) }
        Recap {
            label: I18n.tr("Wallpaper")
            title: Welcome.wallpaperName
            detail: Welcome.wallpaperSource === "wallhaven" ? I18n.tr("From Wallhaven")
                : Welcome.wallpaperSource === "none" ? I18n.tr("Choose a wallpaper") : I18n.tr("From your pictures")
            visual: Image {
                visible: Welcome.wallpaperSource !== "none"
                width: visible ? Kiosk.px(44) : 0
                height: Kiosk.px(26)
                source: Wallpaper.current
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: 200
            }
        }
        Recap {
            label: I18n.tr("Style")
            title: I18n.format("%1, %2", [Settings.effectiveMode === "light" ? I18n.tr("Light") : I18n.tr("Dark"), root.colours])
            detail: I18n.format("%1 · glass %2", [root.textSize, Settings.glassEnabled && !Settings.highContrast ? I18n.tr("on") : I18n.tr("off")])
            visual: Rectangle {
                width: Kiosk.px(18)
                height: width
                radius: width / 2
                color: Theme.accent
                border.width: Kiosk.hair
                border.color: "#24ffffff"
            }
        }
        Recap {
            label: I18n.tr("Shortcuts")
            title: I18n.tr("Super + K shows them all")
            detail: I18n.tr("Change any in Settings")
        }
        Item { width: 1; height: Kiosk.px(root.full ? 14 : 24) }
        // What the system check found, in the shell's own words, so it reads
        // the same without an AI account: the findings, each with the place
        // that fixes it, and Ask Cybex for all of them. The guide steps aside
        // for either.
        Column {
            id: check
            readonly property bool waiting: Doctor.running || (Doctor.report === null && Doctor.error === "")
            readonly property bool failed: Doctor.report === null && !waiting
            readonly property int count: Doctor.attention.length
            // Three lines fit; with more, two and a count.
            readonly property var shown: waiting || failed ? [] : Doctor.attention.slice(0, count > 3 ? 2 : 3)
            readonly property bool warn: !waiting && (failed || count > 0)
            width: parent.width
            Accessible.role: Accessible.Grouping
            Accessible.name: I18n.tr("System check")
            Item {
                width: parent.width
                height: Kiosk.px(38)
                // How it went, still: searching while the check runs, a warning
                // when it could not run or found something, a tick when all is well.
                KioskIcon {
                    id: checkIcon
                    objectName: "readyCheckIcon"
                    anchors.verticalCenter: parent.verticalCenter
                    name: check.waiting ? "search" : check.warn ? "alert-triangle" : "circle-check"
                    designSize: 24
                    color: check.warn ? Kiosk.amber : check.waiting ? Kiosk.fog : Kiosk.ink
                    Accessible.ignored: true
                }
                KioskText {
                    anchors.left: checkIcon.right
                    anchors.leftMargin: Kiosk.px(12)
                    anchors.right: checkAction.left
                    anchors.rightMargin: Kiosk.px(16)
                    anchors.verticalCenter: parent.verticalCenter
                    text: check.waiting ? I18n.tr("Checking this computer…")
                        : check.failed ? I18n.tr("The system check could not run")
                        : check.count === 0 ? I18n.tr("This computer looks good")
                        : check.count === 1 ? I18n.tr("1 thing to look at")
                        : I18n.format("%1 things to look at", [check.count])
                    size: 20
                    font.weight: Font.Bold
                    tone: check.warn ? "amber" : "ink"
                    elide: Text.ElideRight
                    Accessible.role: Accessible.Heading
                }
                Row {
                    id: checkAction
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    KioskLink {
                        id: askButton
                        objectName: "readyAskAssistant"
                        visible: Assistant.agentReady && check.count > 0
                        text: I18n.tr("Ask Cybex")
                        size: 17
                        Accessible.description: I18n.tr("Ask Cybex explains what the check found and helps fix it.")
                        enabled: !Assistant.busy
                        onClicked: {
                            Welcome.stepAside(false);
                            Assistant.checkSystem();
                        }
                    }
                    KioskLink {
                        objectName: "readyConnectAssistant"
                        visible: Assistant.available && !Assistant.agentReady && check.count > 0
                        text: I18n.tr("Connect the assistant")
                        size: 17
                        onClicked: Welcome.leave("connect")
                    }
                    KioskLink {
                        visible: check.failed
                        text: I18n.tr("Try again")
                        size: 17
                        onClicked: Doctor.refresh()
                    }
                }
            }
            KioskText {
                visible: check.shown.length === 0
                leftPadding: Kiosk.px(36)
                width: parent.width
                text: check.waiting ? I18n.tr("Drivers, services, sound, storage and firmware.")
                    : check.failed ? Doctor.error
                    : I18n.tr("Drivers, services, sound, storage and firmware were checked.")
                size: 17
                tone: "fog"
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            Repeater {
                model: check.shown
                delegate: Item {
                    id: finding
                    required property var modelData
                    readonly property string place: root.placeLabel(modelData.id)
                    width: check.width
                    height: Kiosk.px(31)
                    // What doesn't work before what could be better.
                    Rectangle {
                        x: Kiosk.px(9)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Kiosk.px(6)
                        height: width
                        radius: width / 2
                        color: finding.modelData.state === "problem" ? Kiosk.amber : Kiosk.line2
                    }
                    KioskText {
                        anchors.left: parent.left
                        anchors.leftMargin: Kiosk.px(36)
                        anchors.right: placeLink.visible ? placeLink.left : parent.right
                        anchors.rightMargin: placeLink.visible ? Kiosk.px(16) : 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: Doctor.sentence(finding.modelData)
                        size: 17
                        elide: Text.ElideRight
                    }
                    KioskLink {
                        id: placeLink
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        // Sized by its text alone: binding width to
                        // visibility here looped (Binding loop on width).
                        visible: finding.place !== ""
                        text: finding.place
                        size: 17
                        onClicked: root.openPlace(finding.modelData.id)
                    }
                }
            }
            KioskText {
                visible: check.shown.length > 0 && check.count > check.shown.length
                leftPadding: Kiosk.px(36)
                text: I18n.format("And %1 more", [check.count - check.shown.length])
                size: 17
                tone: "fog"
            }
        }
    }
    Row {
        x: Kiosk.px(56)
        y: Kiosk.px(622)
        height: Kiosk.px(68)
        spacing: Kiosk.px(30)
        KioskButton {
            kind: "primary"
            text: I18n.tr("Start using Cybex OS")
            icon: "chevron_right"
            iconRight: true
            onClicked: Welcome.finish()
        }
        // Signed in: the guide's last word is a first question.
        KioskLink {
            objectName: "readyTryQuestion"
            anchors.verticalCenter: parent.verticalCenter
            visible: Assistant.agentReady
            text: I18n.tr("Try a question")
            size: 19
            Accessible.description: I18n.tr("Finishes the guide and opens Ask Cybex.")
            onClicked: Welcome.finish(true)
        }
    }
    // Under the line, where the other steps have the steps' names.
    Row {
        x: Kiosk.px(56)
        y: Kiosk.px(736)
        height: Kiosk.px(44)
        spacing: Kiosk.px(26)
        KioskText {
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Whenever you like, in Settings:")
            size: 17
            tone: "fog"
        }
        Repeater {
            model: Welcome.checklist
            delegate: Row {
                id: extra
                required property var modelData
                readonly property string name: root.labels[modelData.id] || modelData.id
                readonly property bool done: modelData.done === true
                height: parent.height
                spacing: Kiosk.px(6)
                KioskIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: extra.done
                    name: "check"
                    color: Kiosk.ink
                }
                KioskLink {
                    anchors.verticalCenter: parent.verticalCenter
                    text: extra.name
                    size: 17
                    Accessible.name: extra.done ? I18n.format("%1: %2", [extra.name, I18n.tr("Done")]) : extra.name
                    Accessible.description: I18n.tr("Each one opens its page in Settings. The guide steps aside while you are there.")
                    onClicked: {
                        Welcome.stepAside(false);
                        Settings.showPanel(extra.modelData.page);
                    }
                }
            }
        }
    }
}
