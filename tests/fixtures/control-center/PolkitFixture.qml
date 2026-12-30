import QtQuick
import Quickshell.Io

// Only copied into the private Sway session. No agent, PAM or real account.
Item {
    id: agent
    required property var panel
    readonly property bool isRegistered: false
    property var flow: null

    Component {
        id: request
        QtObject {
            property string actionId: "org.cybexos.request.apply"
            property string message: "Authentication is needed: install the prepared update or system change"
            property var identities: [{ string: "john", displayName: "John" }]
            property var selectedIdentity: identities[0]
            property bool isCompleted: false
            property bool isSuccessful: false
            property bool isCancelled: false
            property bool isResponseRequired: false
            property bool responseVisible: false
            property string inputPrompt: "Password:"
            property string supplementaryMessage: "Place your finger on the fingerprint reader"
            property bool supplementaryIsError: false
            signal authenticationFailed()
            function cancelAuthenticationRequest() { isCancelled = true; }
            function submit(value) {
                isResponseRequired = false;
                if (value === "example") {
                    Qt.callLater(() => {
                        isSuccessful = true;
                        isCompleted = true;
                    });
                } else {
                    Qt.callLater(() => {
                        authenticationFailed();
                        isResponseRequired = true;
                    });
                }
            }
        }
    }

    IpcHandler {
        target: "test-request"
        function step(name: string): void {
            if (name === "start") {
                const old = agent.flow;
                agent.flow = request.createObject(agent);
                if (old) old.destroy();
            } else if (name === "retry") {
                agent.flow.supplementaryIsError = true;
                agent.flow.supplementaryMessage = "Failed to match fingerprint";
            } else if (name === "key") {
                agent.flow.supplementaryIsError = false;
                agent.flow.supplementaryMessage = "Touch your security key";
            } else if (name === "password") {
                agent.flow.isResponseRequired = true;
            } else if (name === "success") {
                agent.flow.isSuccessful = true;
                agent.flow.isCompleted = true;
                agent.flow.destroy();
                agent.flow = null;
            } else if (name === "cancel") {
                agent.flow.isCancelled = true;
            }
        }
        function state(): string {
            const view = panel.loadedPrompt;
            const top = view ? view.mapToItem(panel.contentItem, 0, 0).y : -1;
            return JSON.stringify({ visible: panel.visible, active: panel.active,
                prompt: !!view, top: top, height: view ? view.height : 0,
                screen: panel.height, cue: view ? view.feedbackCue : "",
                retry: !!view && view.cueRetry, failed: !!view && view.attemptFailed,
                details: !!view && view.detailsOpen, cancelled: !!agent.flow && agent.flow.isCancelled });
        }
    }
}
