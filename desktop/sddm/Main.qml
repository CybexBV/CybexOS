// Cybex OS login screen: an SDDM 0.21 theme for its Qt 6 greeter
// (docs/branding.md).
//
// The boot splash's calm screen: black, the wordmark centred 38% from the
// top, where GRUB and Plymouth draw it, and 40 px under it a password field
// like the lock screen's (hyprlock): 286 px wide, radius 12, a 2 px outline
// and a charcoal fill at 85 %, in Space Grotesk. Every login starts the
// Cybex OS session, so there is no session picker. The text is Dutch when
// the system language is, by the shell's rule (docs/shell-translations.md).
//
// SDDM gives a theme `sddm`, `userModel`, `sessionModel`, `keyboard` and
// `config` (theme.conf). The properties that read them are what
// nix/tests/login-screen-preview.qml sets to show the states a test can't
// reach without SDDM's daemon.
import QtQuick
import QtQuick.Shapes

Rectangle {
    id: root
    width: 1440
    height: 900
    color: setting("background", "#000000")

    function setting(key, fallback) {
        const value = config.stringValue(key)
        return value !== "" ? value : fallback
    }

    // The vendor lock screen's colours (desktop/hypr/hyprlock.conf).
    readonly property color ink: setting("ink", "#f2f0ea")
    readonly property color muted: setting("muted", "#b3afa4")
    readonly property color stroke: setting("stroke", "#3a3936")
    readonly property color fill: Qt.rgba(0x20 / 255, 0x1e / 255, 0x1b / 255, 0.85)
    readonly property color accent: setting("accent", "#60a5fa")
    readonly property color red: setting("red", "#ff8f8f")
    readonly property color amber: setting("amber", "#f2c14e")
    readonly property string uiFont: setting("font", "Space Grotesk")
    readonly property string labelFont: setting("labelFont", "JetBrains Mono")
    readonly property string sessionFile: setting("session", "cybexos.desktop")

    // Plymouth's device scale (get_device_scale in its ply-utils.c): 2 when
    // the screen's density is over 1.625 times 135 dpi (110 dpi from 20
    // inches), else 1. The greeter's compositor, Weston, draws every screen
    // at scale 1, so the theme scales itself and the logo keeps the splash's
    // size; a compositor that does scale the screen counts towards it.
    readonly property real pixelRatio: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
    readonly property real u: {
        const density = Screen.pixelDensity // logical pixels per millimetre
        if (!(density > 0) || Screen.width <= 0 || Screen.height <= 0)
            return 1
        const widthMm = Math.round(Screen.width / density)
        const heightMm = Math.round(Screen.height / density)
        // Displays that report their aspect ratio as their size.
        if ([[160, 90], [160, 100], [16, 9], [16, 10]].some(size => size[0] === widthMm && size[1] === heightMm))
            return 1
        const dpi = density * 25.4 * pixelRatio
        const inches = Math.hypot(Screen.width, Screen.height) / (density * 25.4)
        const device = dpi / (inches >= 20 ? 110 : 135) > 1.625 ? 2 : 1
        return Math.max(1, device / pixelRatio)
    }

    // The first of LC_ALL, LC_MESSAGES and LANG that names a language, as
    // Qt reads it (LANGUAGE first, as gettext does).
    property string language: {
        const languages = Qt.locale().uiLanguages
        const first = String(languages && languages.length > 0 ? languages[0] : Qt.locale().name)
        return /^nl([-_.]|$)/i.test(first) ? "nl" : "en"
    }
    readonly property var dutch: ({
        "Password": "Wachtwoord",
        "Password for %1": "Wachtwoord voor %1",
        "User name": "Gebruikersnaam",
        "Choose who logs in": "Kies wie inlogt",
        "Wrong password. Try again.": "Onjuist wachtwoord. Probeer het opnieuw.",
        "Caps Lock is on": "Caps Lock staat aan",
        "Restart": "Opnieuw opstarten",
        "Shut down": "Uitschakelen"
    })
    function tr(text) {
        return language === "nl" && dutch[text] ? dutch[text] : text
    }

    // The accounts SDDM lists, as {name, realName}: the last one to log in
    // is chosen, else the first.
    property var users: userModel
    property int lastUserIndex: userModel.lastIndex
    property var people: []
    property int userIndex: -1
    readonly property int current: people.length === 0 ? -1
        : userIndex >= 0 && userIndex < people.length ? userIndex
        : Math.min(Math.max(lastUserIndex, 0), people.length - 1)
    readonly property var person: current >= 0 && people[current] ? people[current] : null
    readonly property string userName: person ? person.name : typedName.text.trim()

    function addPerson(index, name, realName) {
        const list = people.slice()
        list[index] = { name: name, realName: realName || name }
        people = list
    }

    Instantiator {
        model: root.users
        delegate: QtObject {
            Component.onCompleted: root.addPerson(index, model.name, model.realName)
        }
    }

    // Always the Cybex OS session, whatever was used last; without it, the
    // last one (NixOS's default session until somebody logs in).
    property int sessionIndex: sessionModel.lastIndex
    Instantiator {
        model: sessionModel
        delegate: QtObject {
            Component.onCompleted: if (model.file === root.sessionFile) root.sessionIndex = index
        }
    }

    property bool busy: false
    property bool failed: false
    // What PAM says beside a refusal, such as a locked account.
    property string message: ""
    // SDDM's Wayland keyboard backend never reports Caps Lock, so the typed
    // letters tell too: a capital without Shift, or a small one with it.
    property bool capsLock: keyboard.capsLock
    property bool capsTyped: false
    readonly property bool capsOn: capsLock || capsTyped
    property bool canReboot: sddm.canReboot
    property bool canPowerOff: sddm.canPowerOff
    property bool pickerOpen: false
    property date now: new Date()

    function submit() {
        if (busy || userName === "" || password.text.length === 0)
            return
        failed = false
        message = ""
        busy = true
        sddm.login(userName, password.text, sessionIndex)
    }

    function choose(index) {
        userIndex = index
        pickerOpen = false
        failed = false
        message = ""
        password.text = ""
        password.forceActiveFocus()
    }

    function focusField() {
        if (people.length === 0)
            typedName.forceActiveFocus()
        else
            password.forceActiveFocus()
    }

    onPickerOpenChanged: {
        if (pickerOpen) {
            list.currentIndex = Math.max(current, 0)
            list.forceActiveFocus()
        } else if (list.activeFocus) {
            password.forceActiveFocus()
        }
    }

    Connections {
        target: sddm
        function onLoginFailed() {
            root.busy = false
            root.failed = true
            password.text = ""
            password.forceActiveFocus()
        }
        function onInformationMessage(text) {
            root.message = text
        }
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: root.now = new Date()
    }

    // A Tabler outline icon (24 px grid, 2 px stroke) from its SVG paths.
    component TablerIcon: Item {
        id: icon
        property var paths: []
        property color color: root.ink
        property real size: 16 * root.u
        width: size
        height: size
        Shape {
            width: 24
            height: 24
            scale: icon.size / 24
            transformOrigin: Item.TopLeft
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: icon.color
                strokeWidth: 2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: icon.paths.join(" ") }
            }
        }
    }

    component Notice: Row {
        id: notice
        property alias icon: glyph.paths
        property alias text: label.text
        property color tint: root.muted
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 8 * root.u
        TablerIcon {
            id: glyph
            color: notice.tint
            anchors.verticalCenter: parent.verticalCenter
        }
        Text {
            id: label
            color: notice.tint
            font.family: root.uiFont
            font.pixelSize: 14 * root.u
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    component FooterButton: Rectangle {
        id: button
        property alias icon: glyph.paths
        property alias text: label.text
        signal clicked()
        readonly property bool lit: area.containsMouse || activeFocus
        height: 34 * root.u
        width: content.implicitWidth + 24 * root.u
        radius: 8 * root.u
        color: area.pressed ? "#1fffffff" : lit ? "#12ffffff" : "transparent"
        border.width: activeFocus ? 2 : 0
        border.color: root.accent
        activeFocusOnTab: true
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
        Keys.onSpacePressed: clicked()
        Row {
            id: content
            anchors.centerIn: parent
            spacing: 8 * root.u
            TablerIcon {
                id: glyph
                color: button.lit ? root.ink : root.muted
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                id: label
                color: button.lit ? root.ink : root.muted
                font.family: root.labelFont
                font.pixelSize: 13 * root.u
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            onClicked: button.clicked()
        }
        Accessible.role: Accessible.Button
        Accessible.name: label.text
        Accessible.onPressAction: clicked()
    }

    // Soft radial ambient aura that blooms gently after Plymouth's black frame
    // hands over, giving the login screen calm optical depth with zero flash.
    Shape {
        id: ambientAura
        anchors.centerIn: parent
        width: Math.min(root.width, 760 * root.u)
        height: Math.min(root.height, 560 * root.u)
        opacity: 0
        Component.onCompleted: opacity = 1
        Behavior on opacity { NumberAnimation { duration: 480; easing.type: Easing.OutCubic } }

        ShapePath {
            strokeColor: "transparent"
            fillGradient: RadialGradient {
                centerX: ambientAura.width / 2
                centerY: ambientAura.height * 0.46
                focalX: ambientAura.width / 2
                focalY: ambientAura.height * 0.46
                centerRadius: ambientAura.width * 0.48
                GradientStop { position: 0.0; color: "#1c60a5fa" }
                GradientStop { position: 0.45; color: "#0960a5fa" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
            PathRectangle {
                x: 0; y: 0
                width: ambientAura.width
                height: ambientAura.height
            }
        }
    }

    // The brand's wordmark (assets/brand/logo/svg/cybexos-logo-on-dark.svg),
    // at the splash's size: 189 x 44.
    Image {
        id: logo
        source: "logo.svg"
        width: 189 * root.u
        height: 44 * root.u
        sourceSize: Qt.size(width * root.pixelRatio, height * root.pixelRatio)
        fillMode: Image.PreserveAspectFit
        smooth: true
        x: Math.round((root.width - width) / 2)
        y: Math.round(root.height * 0.38 - height / 2)
    }

    Rectangle {
        id: field
        property real shakeOffset: 0
        width: 286 * root.u
        height: 48 * root.u
        x: Math.round((root.width - width) / 2) + shakeOffset
        y: logo.y + logo.height + 40 * root.u
        radius: 12 * root.u
        color: root.fill
        border.width: 2 * root.u
        border.color: root.failed ? root.red : root.busy ? root.accent : root.stroke
        Behavior on border.color { ColorAnimation { duration: 150 } }

        SequentialAnimation {
            id: failShake
            running: false
            NumberAnimation { target: field; property: "shakeOffset"; to: -8 * root.u; duration: 45; easing.type: Easing.OutQuad }
            NumberAnimation { target: field; property: "shakeOffset"; to: 7 * root.u; duration: 55; easing.type: Easing.InOutQuad }
            NumberAnimation { target: field; property: "shakeOffset"; to: -4 * root.u; duration: 50; easing.type: Easing.InOutQuad }
            NumberAnimation { target: field; property: "shakeOffset"; to: 2 * root.u; duration: 45; easing.type: Easing.InOutQuad }
            NumberAnimation { target: field; property: "shakeOffset"; to: 0; duration: 40; easing.type: Easing.OutQuad }
        }

        Connections {
            target: root
            function onFailedChanged() {
                if (root.failed)
                    failShake.restart()
            }
        }

        // Subtle specular glass top-rim highlight matching the shell's optical edge.
        Rectangle {
            x: field.radius
            y: field.border.width
            width: Math.max(0, field.width - field.radius * 2)
            height: Math.max(1, Math.round(1 * root.u))
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#00ffffff" }
                GradientStop { position: 0.5; color: root.busy ? "#6660a5fa" : "#22ffffff" }
                GradientStop { position: 1.0; color: "#00ffffff" }
            }
        }

        TextInput {
            id: password
            anchors.fill: parent
            anchors.leftMargin: 16 * root.u
            anchors.rightMargin: 16 * root.u
            verticalAlignment: TextInput.AlignVCenter
            echoMode: TextInput.Password
            // The dots below draw the masked text, centred like hyprlock's.
            color: "transparent"
            selectionColor: "transparent"
            selectedTextColor: "transparent"
            cursorDelegate: Item {}
            font.family: root.uiFont
            font.pixelSize: 16 * root.u
            focus: true
            activeFocusOnTab: true
            enabled: !root.busy
            onTextEdited: {
                root.failed = false
                root.message = ""
            }
            onAccepted: root.submit()
            Keys.onEscapePressed: text = ""
            Keys.onPressed: event => {
                if (event.key === Qt.Key_CapsLock) {
                    root.capsTyped = !root.capsTyped
                    return
                }
                const typed = event.text
                if (typed.length === 1 && typed.toUpperCase() !== typed.toLowerCase())
                    root.capsTyped = (typed === typed.toUpperCase()) !== ((event.modifiers & Qt.ShiftModifier) !== 0)
            }
            Accessible.name: root.person ? root.tr("Password for %1").replace("%1", root.person.realName) : root.tr("Password")
        }

        Text {
            anchors.centerIn: parent
            visible: password.length === 0
            text: root.tr("Password")
            color: root.muted
            font.family: root.uiFont
            font.pixelSize: 16 * root.u
        }

        Row {
            anchors.centerIn: parent
            spacing: 7 * root.u
            Repeater {
                model: Math.min(password.length, 14)
                Rectangle {
                    id: dot
                    width: 9 * root.u
                    height: width
                    radius: width / 2
                    color: root.ink
                    scale: 0.45
                    Component.onCompleted: scale = 1.0
                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutBack } }
                }
            }
        }
    }

    // Who logs in. With more than one account it opens the list of them.
    Rectangle {
        id: who
        visible: root.person !== null
        readonly property bool many: root.people.length > 1
        readonly property bool lit: many && (whoArea.containsMouse || activeFocus || root.pickerOpen)
        anchors.horizontalCenter: field.horizontalCenter
        y: field.y + field.height + 10 * root.u
        width: whoRow.implicitWidth + 20 * root.u
        height: whoRow.implicitHeight + 12 * root.u
        radius: 8 * root.u
        color: lit ? "#12ffffff" : "transparent"
        border.width: activeFocus ? 2 : 0
        border.color: root.accent
        activeFocusOnTab: many
        Keys.onReturnPressed: root.pickerOpen = true
        Keys.onEnterPressed: root.pickerOpen = true
        Keys.onSpacePressed: root.pickerOpen = true
        Keys.onDownPressed: root.pickerOpen = true
        Row {
            id: whoRow
            anchors.centerIn: parent
            spacing: 6 * root.u
            Text {
                text: root.person ? root.person.realName : ""
                color: root.ink
                font.family: root.uiFont
                font.pixelSize: 16 * root.u
                font.weight: Font.Medium
                anchors.verticalCenter: parent.verticalCenter
            }
            TablerIcon {
                visible: who.many
                color: who.lit ? root.ink : root.muted
                // Tabler chevron-down
                paths: ["M6 9l6 6l6 -6"]
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        MouseArea {
            id: whoArea
            anchors.fill: parent
            enabled: who.many
            hoverEnabled: true
            cursorShape: who.many ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.pickerOpen = !root.pickerOpen
        }
        Accessible.role: who.many ? Accessible.Button : Accessible.StaticText
        Accessible.name: who.many ? root.tr("Choose who logs in") : (root.person ? root.person.realName : "")
        Accessible.onPressAction: root.pickerOpen = true
    }

    // Without an account SDDM lists, the name is typed.
    Item {
        id: nameSlot
        visible: root.people.length === 0
        anchors.horizontalCenter: field.horizontalCenter
        y: field.y + field.height + 10 * root.u
        width: field.width
        height: 34 * root.u
        TextInput {
            id: typedName
            anchors.fill: parent
            horizontalAlignment: TextInput.AlignHCenter
            verticalAlignment: TextInput.AlignVCenter
            color: root.ink
            selectionColor: root.accent
            font.family: root.uiFont
            font.pixelSize: 16 * root.u
            font.weight: Font.Medium
            activeFocusOnTab: nameSlot.visible
            enabled: !root.busy
            onAccepted: password.forceActiveFocus()
            Accessible.name: root.tr("User name")
        }
        Text {
            anchors.centerIn: parent
            visible: typedName.length === 0
            text: root.tr("User name")
            color: root.muted
            font.family: root.uiFont
            font.pixelSize: 16 * root.u
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            width: 160 * root.u
            height: Math.max(1, root.u)
            color: typedName.activeFocus ? root.accent : root.stroke
        }
    }

    Column {
        anchors.horizontalCenter: field.horizontalCenter
        y: Math.max(who.y + who.height, nameSlot.y + nameSlot.height) + 16 * root.u
        spacing: 10 * root.u
        Notice {
            visible: root.failed
            tint: root.red
            text: root.tr("Wrong password. Try again.")
            // Tabler alert-circle
            icon: ["M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", "M12 8v4", "M12 16h.01"]
        }
        Notice {
            visible: root.message !== ""
            text: root.message
            // Tabler info-circle
            icon: ["M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", "M12 9h.01", "M11 12h1v4h1"]
        }
        Notice {
            visible: root.capsOn
            tint: root.amber
            text: root.tr("Caps Lock is on")
            // Tabler arrow-big-up-line
            icon: ["M9 12h-3.586a1 1 0 0 1 -.707 -1.707l6.586 -6.586a1 1 0 0 1 1.414 0l6.586 6.586a1 1 0 0 1 -.707 1.707h-3.586v3h-6v-3z",
                   "M9 20h6"]
        }
    }

    // A click beside the list closes it.
    MouseArea {
        anchors.fill: parent
        enabled: root.pickerOpen
        onClicked: root.pickerOpen = false
    }

    Rectangle {
        id: picker
        visible: root.pickerOpen
        anchors.horizontalCenter: field.horizontalCenter
        y: who.y + who.height + 6 * root.u
        width: field.width
        height: list.height + 12 * root.u
        radius: 12 * root.u
        color: Qt.rgba(0x20 / 255, 0x1e / 255, 0x1b / 255, 0.97)
        border.width: 2 * root.u
        border.color: root.stroke

        ListView {
            id: list
            x: 6 * root.u
            y: 6 * root.u
            width: parent.width - 12 * root.u
            height: Math.min(root.people.length, 6) * 40 * root.u
            clip: true
            model: root.people
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationWraps: true
            Keys.onReturnPressed: root.choose(currentIndex)
            Keys.onEnterPressed: root.choose(currentIndex)
            Keys.onSpacePressed: root.choose(currentIndex)
            Keys.onEscapePressed: {
                root.pickerOpen = false
                who.forceActiveFocus()
            }
            Keys.onTabPressed: root.pickerOpen = false
            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                width: ListView.view.width
                height: 40 * root.u
                radius: 8 * root.u
                color: ListView.isCurrentItem ? "#1fffffff" : "transparent"
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 12 * root.u
                    anchors.right: mark.left
                    anchors.rightMargin: 8 * root.u
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.realName
                    elide: Text.ElideRight
                    color: root.ink
                    font.family: root.uiFont
                    font.pixelSize: 15 * root.u
                }
                TablerIcon {
                    id: mark
                    visible: row.index === root.current
                    anchors.right: parent.right
                    anchors.rightMargin: 12 * root.u
                    anchors.verticalCenter: parent.verticalCenter
                    color: root.accent
                    // Tabler check
                    paths: ["M5 12l5 5l10 -10"]
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onEntered: list.currentIndex = row.index
                    onClicked: root.choose(row.index)
                }
                Accessible.role: Accessible.ListItem
                Accessible.name: row.modelData.realName
            }
        }
    }

    Item {
        id: footer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 20 * root.u
        height: 34 * root.u

        // 24-hour, like the lock screen's clock.
        Text {
            x: 12 * root.u
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatTime(root.now, "HH:mm")
            color: root.muted
            font.family: root.labelFont
            font.pixelSize: 13 * root.u
        }

        Row {
            anchors.right: parent.right
            spacing: 4 * root.u
            FooterButton {
                visible: root.canReboot
                text: root.tr("Restart")
                // Tabler refresh
                icon: ["M20 11a8.1 8.1 0 0 0 -15.5 -2m-.5 -4v4h4", "M4 13a8.1 8.1 0 0 0 15.5 2m.5 4v-4h-4"]
                onClicked: sddm.reboot()
            }
            FooterButton {
                visible: root.canPowerOff
                text: root.tr("Shut down")
                // Tabler power (desktop/boot/icon-paths.json)
                icon: ["M7 6a7.75 7.75 0 1 0 10 0", "M12 4l0 8"]
                onClicked: sddm.powerOff()
            }
        }
    }

    Component.onCompleted: Qt.callLater(focusField)
}
