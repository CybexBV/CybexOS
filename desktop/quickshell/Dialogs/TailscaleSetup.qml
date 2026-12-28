import QtQuick
import "../Common"
import "../Popovers"

// Adding this computer to a Tailscale network: the sign-in itself happens in
// the browser (Tailscale.qml), and this says how it stands.
DialogPage {
    id: root

    glyph: "devices"
    tint: "#306cbd"
    title: Tailscale.connected ? I18n.tr("Tailscale") : I18n.tr("Connect to Tailscale")
    detail: Tailscale.connected ? I18n.tr("This computer is connected")
        : Tailscale.needsApproval ? I18n.tr("Waiting for approval")
        : root.problem !== "" ? I18n.tr("Not connected yet")
        : Tailscale.authPending ? Tailscale.statusText : I18n.tr("A private network of your own computers")

    property bool copied: false
    readonly property string problem: Tailscale.actionError !== "" || Tailscale.statusError !== "" || Tailscale.missing
        ? Tailscale.actionError || Tailscale.statusText : ""

    Claim {
        active: true
        onClaimed: Tailscale.acquireLive()
        onReleased: Tailscale.releaseLive()
    }

    DialogText {
        text: Tailscale.connected ? [Tailscale.host, Tailscale.net, Tailscale.ip].filter(part => part !== "").join(" · ")
            : Tailscale.needsApproval ? I18n.tr("Your organization has to approve this computer first. It connects by itself once they have.")
            : Tailscale.authPending ? I18n.tr("Sign in and approve this computer in your browser. You can close this meanwhile.")
            : I18n.tr("Sign in to add this computer. Your browser opens Tailscale's sign-in page.")

        PanelButton {
            objectName: "tailscaleCopy"
            visible: Tailscale.authUrl !== ""
            label: root.copied ? I18n.tr("Copied") : I18n.tr("Copy sign-in link")
            glyph: root.copied ? "check" : "content_copy"
            onTriggered: {
                Tailscale.copySignInLink();
                root.copied = true;
            }
        }
    }

    DialogFoot {
        text: root.problem
        ink: Theme.redText

        DialogButton {
            objectName: "tailscaleStop"
            visible: Tailscale.authPending && !Tailscale.busy
            label: I18n.tr("Stop connecting")
            onTriggered: Tailscale.startAction(false)
        }
        DialogButton {
            objectName: "tailscaleSignIn"
            visible: !Tailscale.connected && !Tailscale.needsApproval
            primary: true
            label: Tailscale.authUrl !== "" ? I18n.tr("Open browser again")
                : Tailscale.busy ? I18n.tr("Preparing sign-in…")
                : Tailscale.actionError !== "" ? I18n.tr("Try again") : I18n.tr("Continue in browser")
            enabled: (!Tailscale.busy || Tailscale.authUrl !== "") && !Tailscale.missing
            onTriggered: Tailscale.signIn()
        }
        DialogButton {
            visible: Tailscale.connected || Tailscale.needsApproval
            label: I18n.tr("Done")
            onTriggered: root.closed()
        }
    }
}
