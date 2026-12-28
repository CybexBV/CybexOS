pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io
import "../Common"
import "../Common/PasswordHelpers.js" as PasswordHelpers
import "../Popovers"
import "../Popovers/Drawer"

// Changing your password, for signing in and for the disk at once. The two
// lines go straight to the authorized worker's stdin and are emptied as they
// are sent; nothing else ever holds them (docs/password-change.md).
DialogPage {
    id: root

    readonly property bool working: worker.running
    readonly property bool enough: PasswordHelpers.long(next.text)
    property bool revealed: false
    property bool done: false
    // How the last try went, and the worker's own words where we have none.
    property string answer: ""
    property string reason: ""
    // Which line it was about.
    property string wrong: ""

    glyph: "key"
    tint: "#0d8185"
    title: I18n.tr("Change your password")
    detail: I18n.tr("For signing in and for the disk")
    gap: Theme.scaled(7)
    closeName: working ? "" : I18n.tr("Close")

    function takeFocus() {
        if (root.done)
            finish.forceActiveFocus();
        else
            (now.text === "" ? now : next).input.forceActiveFocus();
    }

    function empty() {
        now.text = "";
        next.text = "";
        revealed = false;
    }

    function submit() {
        if (working)
            return;
        answer = "";
        reason = "";
        wrong = now.text === "" ? "now" : !enough ? "next" : "";
        if (wrong !== "") {
            (wrong === "now" ? now : next).input.forceActiveFocus();
            return;
        }
        worker.running = true;
    }

    onWorkingChanged: PasswordChange.working = working
    Component.onDestruction: {
        empty();
        PasswordChange.working = false;
    }

    component Line: WellField {
        width: parent ? parent.width : implicitWidth
        height: Theme.scaled(38)
        radius: Theme.controlRowRadius + 2
        enabled: !root.working
        opacity: enabled ? 1 : 0.6
        input.echoMode: root.revealed ? TextInput.Normal : TextInput.Password
        input.passwordCharacter: "•"
        input.passwordMaskDelay: 0
        input.maximumLength: 1024
        // Shown or not, no keyboard may learn it or finish it for you.
        input.inputMethodHints: Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
        onEdited: {
            root.answer = "";
            root.reason = "";
            root.wrong = "";
        }
    }

    Line {
        id: now
        objectName: "passwordNow"
        visible: !root.done
        placeholder: I18n.tr("The one you have now")
        accessibleName: I18n.tr("The password you have now")
        invalid: root.wrong === "now"
        onAccepted: next.input.forceActiveFocus()
    }

    Line {
        id: next
        objectName: "passwordNext"
        visible: !root.done
        placeholder: I18n.tr("The new one, 8 letters or more")
        accessibleName: I18n.tr("The new password")
        invalid: root.wrong === "next"
        onAccepted: root.submit()

        DrawerIconButton {
            objectName: "passwordReveal"
            width: Theme.scaled(30)
            height: width
            glyph: root.revealed ? "visibility_off" : "visibility"
            accessibleName: root.revealed ? I18n.tr("Hide both passwords") : I18n.tr("Show both passwords")
            onClicked: {
                root.revealed = !root.revealed;
                next.input.forceActiveFocus();
            }
        }
    }

    DialogText {
        objectName: "passwordAnswer"
        visible: root.answer !== ""
        text: root.answer
        reason: root.reason
        ink: root.done ? Theme.textHi : Theme.redText
    }

    DialogFoot {
        lead: root.done ? Theme.scaled(3) : Theme.scaled(8)
        text: root.done ? "" : root.working ? I18n.tr("Changing it. This takes a moment…")
            : root.wrong === "now" ? I18n.tr("Type the one you have now as well")
            : next.text === "" ? root.wrong === "next" ? I18n.tr("8 letters or more") : I18n.tr("You will be asked to allow it")
            : root.enough ? I18n.tr("Long enough") : I18n.tr("8 letters or more")
        ink: root.wrong !== "" ? Theme.redText : !root.working && root.enough ? Theme.ok : Theme.textDim

        DialogButton {
            objectName: "passwordCancel"
            visible: !root.done
            enabled: !root.working
            label: I18n.tr("Cancel")
            onTriggered: root.closed()
        }
        DialogButton {
            objectName: "passwordChange"
            visible: !root.done
            primary: true
            enabled: !root.working
            label: I18n.tr("Change")
            onTriggered: root.submit()
        }
        DialogButton {
            id: finish
            objectName: "passwordDone"
            visible: root.done
            primary: true
            label: I18n.tr("Done")
            onTriggered: root.closed()
        }
    }

    Process {
        id: worker
        property string body: ""
        property int lastExit: 127

        command: PasswordHelpers.command(OsBase.base)
        stdinEnabled: true
        stdout: StdioCollector { onStreamFinished: worker.body = text }
        // Never shown or logged.
        stderr: StdioCollector {}
        onStarted: {
            write(PasswordHelpers.request(now.text, next.text));
            root.empty();
            // The worker reads to the end of it.
            stdinEnabled = false;
        }
        onExited: exitCode => lastExit = exitCode
        onRunningChanged: {
            if (running) {
                body = "";
                lastExit = 127;
                return;
            }
            stdinEnabled = true;
            root.empty();
            const result = PasswordHelpers.outcome(body, lastExit);
            root.done = result.done;
            root.answer = I18n.tr(result.text);
            root.reason = result.reason;
            Qt.callLater(root.takeFocus);
        }
    }
}
