pragma ComponentBehavior: Bound
import QtQuick
import "Common"
import "Common/PolkitHelpers.js" as PolkitHelpers
import "Settings" as SettingsUi

// Only the active conversation owns an input. The window destroys this view
// when it closes; responses go directly to Polkit, never through IPC or a
// command line. Keeping the view separate also permits real-engine fixtures.
FocusScope {
    id: root

    required property var flow
    property bool island: false
    // What the prepared deployment changes and who is signed in, from the window.
    property string changeKind: ""
    property string user: ""
    property bool detailsOpen: false
    property bool revealed: false
    property bool attemptFailed: false
    property bool capsOn: false
    // How many characters were sent, so the dots stay while they are checked.
    property int submitted: 0
    property bool checking: false
    property string feedback: ""
    property bool feedbackError: false
    readonly property bool finished: !flow || flow.isCompleted || flow.isCancelled
    readonly property bool responseRequired: !finished && flow.isResponseRequired
    readonly property bool responseFocused: response.activeFocus
    readonly property bool secret: !flow || !flow.responseVisible
    // A code or a question from PAM is shown as it is; "Password: " is ours.
    readonly property bool asksPassword: secret && PolkitHelpers.passwordPrompt(flow ? flow.inputPrompt : "")
    readonly property var ask: PolkitHelpers.describe(flow ? flow.actionId : "", flow ? flow.message : "", changeKind)
    readonly property string title: I18n.format(ask.title, [ask.argument])
    readonly property string person: PolkitHelpers.personName(flow ? flow.selectedIdentity : null)
    readonly property bool ownAccount: user === "" || !flow || PolkitHelpers.login(flow.selectedIdentity) === user
    readonly property string prompt: !asksPassword && flow && flow.inputPrompt ? PolkitHelpers.promptLabel(flow.inputPrompt)
        : !asksPassword ? I18n.tr("Response")
        : ownAccount ? I18n.tr("Password") : I18n.format("Password of %1", [person])
    readonly property bool hasError: attemptFailed || (feedbackError && feedbackCue === "")
    // A fingerprint or security-key step that PAM announced (docs/hardware-security.md).
    // Its message stays the flow's feedback after the step hands over to the
    // password, so it only speaks while no response is requested.
    readonly property string feedbackCue: PolkitHelpers.authenticationCue(feedback)
    readonly property bool cueActive: feedbackCue !== "" && !responseRequired && !finished
    readonly property color touchInk: cueRetry ? Theme.redText : Island.ink
    property bool cueRetry: false
    onFeedbackCueChanged: if (feedbackCue !== "fingerprint") cueRetry = false
    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
    readonly property bool waitingHalo: cueActive
    property real failProgress: 0.0
    readonly property bool haloActive: Theme.opticalEffects && gpuReady && root.visible
        && (waitingHalo || failProgress > 0.001)
    // The box shakes when the answer is wrong: the window moves the card by it.
    property real shake: 0

    readonly property int blockRadius: Theme.assistantBlockRadius
    readonly property int blockSpacing: island ? Theme.px(18) : Theme.scaled(18)

    function detailText() {
        if (ask.message !== "")
            return ask.message;
        if (ask.detail !== "")
            return I18n.tr(ask.detail);
        if (cueActive || !asksPassword)
            return I18n.tr("Confirm that it's you.");
        return ownAccount ? I18n.tr("Enter your password to continue.")
            : I18n.format("Enter the password of %1 to continue.", [person]);
    }

    function statusText() {
        if (attemptFailed)
            return feedback !== "" && feedbackCue === "" ? feedback
                : asksPassword ? I18n.tr("That password isn't right. Try again.")
                : I18n.tr("That didn't work. Try again.");
        if (feedbackCue !== "")
            return feedbackError && responseRequired && feedbackCue === "fingerprint"
                ? I18n.tr("Fingerprint not recognised. Enter your password.") : "";
        return feedback;
    }

    function noteFeedback() {
        // pam_fprintd reports a mismatch as an error, then asks again.
        if (!feedbackError)
            return;
        if (feedbackCue === "fingerprint")
            cueRetry = true;
        signalFailure();
    }

    function signalFailure() {
        if (Theme.opticalEffects)
            failPulse.restart();
        if (!Theme.reducedMotion)
            shaking.restart();
    }

    implicitHeight: content.implicitHeight
    focus: true
    Accessible.role: Accessible.Dialog
    Accessible.name: root.title
    Accessible.description: root.detailText()

    function clearResponse() {
        response.clear();
        revealed = false;
    }

    function focusResponse() {
        if (responseRequired)
            response.forceActiveFocus();
        else
            resting.forceActiveFocus();
    }

    function submit() {
        // Empty responses are valid for some PAM conversations. Polkit, not
        // presentation code, decides whether a response is acceptable.
        if (!responseRequired)
            return;
        feedback = "";
        feedbackError = false;
        attemptFailed = false;
        submitted = secret ? response.text.length : 0;
        checking = true;
        flow.submit(response.text);
        clearResponse();
    }

    function cancel() {
        clearResponse();
        if (!finished)
            flow.cancelAuthenticationRequest();
    }

    onFlowChanged: {
        clearResponse();
        detailsOpen = false;
        attemptFailed = false;
        checking = false;
        cueRetry = false;
        feedback = flow ? flow.supplementaryMessage : "";
        feedbackError = !!(flow && flow.supplementaryIsError);
        Qt.callLater(focusResponse);
    }
    onResponseRequiredChanged: {
        clearResponse();
        if (responseRequired) {
            cueRetry = false;
            checking = false;
        }
        Qt.callLater(focusResponse);
    }
    onFinishedChanged: if (finished) clearResponse()
    Component.onCompleted: Qt.callLater(focusResponse)
    Component.onDestruction: clearResponse()
    Keys.onEscapePressed: cancel()

    Connections {
        target: root.flow
        function onAuthenticationFailed() {
            root.attemptFailed = true;
            root.checking = false;
            root.signalFailure();
            root.clearResponse();
            Qt.callLater(root.focusResponse);
        }
        function onSelectedIdentityChanged() {
            root.clearResponse();
            root.attemptFailed = false;
            root.checking = false;
            root.cueRetry = false;
            root.feedback = "";
            root.feedbackError = false;
            Qt.callLater(root.focusResponse);
        }
        function onInputPromptChanged() { root.clearResponse(); }
        function onResponseVisibleChanged() { root.clearResponse(); }
        function onSupplementaryMessageChanged() {
            root.feedback = root.flow.supplementaryMessage;
            root.feedbackError = root.flow.supplementaryIsError;
            // Polkit starts over after a wrong password, and its first words
            // are the touch step's or none: the mistake is still the news.
            if (!root.feedbackError && root.feedback !== "" && root.feedbackCue === "")
                root.attemptFailed = false;
            root.noteFeedback();
        }
        function onSupplementaryIsErrorChanged() {
            root.feedbackError = root.flow.supplementaryIsError;
            root.noteFeedback();
        }
    }

    NumberAnimation {
        id: failPulse
        target: root
        property: "failProgress"
        from: 0.01
        to: 1.0
        duration: Theme.calm
        easing.type: Easing.OutCubic
        onFinished: root.failProgress = 0.0
    }

    SequentialAnimation {
        id: shaking
        NumberAnimation { target: root; property: "shake"; to: -6; duration: Theme.quick / 2; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "shake"; to: 6; duration: Theme.quick; easing.type: Easing.InOutQuad }
        NumberAnimation { target: root; property: "shake"; to: -3; duration: Theme.quick; easing.type: Easing.InOutQuad }
        NumberAnimation { target: root; property: "shake"; to: 0; duration: Theme.quick; easing.type: Easing.OutQuad }
    }

    component Note: Row {
        id: note
        property string text: ""
        property string glyph: ""
        property color ink: Theme.textMid
        visible: text !== ""
        spacing: Theme.iconTextSpacing

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            visible: note.glyph !== ""
            name: note.glyph
            size: Theme.iconMedium
            color: note.ink
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: note.width - (note.glyph !== "" ? Theme.iconMedium + note.spacing : 0)
            text: note.text
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: note.ink
            wrapMode: Text.Wrap
        }
    }

    component Block: Rectangle {
        radius: root.blockRadius
        color: Theme.chip
    }

    component TouchMark: Item {
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(34)
        height: width

        // Concentric breathing halos while the reader waits,
        // and a red pulse for a finger it doesn't know.
        Loader {
            anchors.centerIn: parent
            width: parent.width * 1.9
            height: width
            active: visible && root.haloActive
            sourceComponent: ShaderEffect {
                id: haloShader
                readonly property color u_accent: root.island ? root.touchInk : Theme.accent
                readonly property color u_ok: Theme.ok
                readonly property color u_error: Theme.redText
                property real u_time: 0.0
                readonly property real u_waiting: root.waitingHalo ? 1.0 : 0.0
                readonly property real u_success: 0.0
                readonly property real u_fail: root.failProgress
                readonly property real u_dark: Theme.dark ? 1.0 : 0.0

                fragmentShader: Qt.resolvedUrl("Shaders/biometric_halo.frag.qsb")

                UniformAnimator {
                    target: haloShader
                    uniform: "u_time"
                    from: 0.0
                    to: 1.0
                    duration: Theme.seconds(2.4)
                    loops: Animation.Infinite
                    running: root.waitingHalo && root.visible && Theme.opticalEffects
                }
            }
        }
        Sym {
            anchors.centerIn: parent
            name: root.feedbackCue === "securityKey" ? "passkey" : "fingerprint"
            size: parent.width
            color: root.island ? root.touchInk : Theme.accentText
        }
    }

    component TouchCue: Column {
        spacing: root.island ? Theme.px(3) : 0
        Text {
            objectName: parent.visible ? "polkitCue" : ""
            width: parent.width
            text: root.cueActive ? I18n.tr(PolkitHelpers.cueText(root.feedbackCue, root.cueRetry)) : ""
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightMedium
            color: root.island && root.cueRetry ? Theme.redText : Theme.textHi
            wrapMode: Text.Wrap
        }
        Text {
            width: parent.width
            text: I18n.tr(PolkitHelpers.CUE_NOTE)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            wrapMode: Text.Wrap
        }
    }

    component DialogAction: SettingsUi.SettingsAction {
        flat: true
        height: root.island ? Math.max(Theme.px(36), Theme.inlineActionHeight) : Theme.scaled(36)
        radius: Theme.chipRadius + 1
        sidePadding: filled ? Theme.scaled(16) : 8
    }

    // Holds the keyboard while there is nothing to type: Escape still cancels,
    // Tab reaches the buttons, and Enter pressed once too often does nothing.
    Item {
        id: resting
        objectName: "polkitResting"
        Accessible.role: Accessible.StaticText
        Accessible.name: root.checking ? I18n.tr("Checking…") : root.cueActive
            ? I18n.tr(PolkitHelpers.cueText(root.feedbackCue, root.cueRetry)) : root.title
        KeyNavigation.tab: cancelButton
        KeyNavigation.backtab: detailsButton
    }

    Column {
        id: content
        width: root.width
        spacing: root.blockSpacing

        Item {
            visible: root.island
            width: parent.width
            height: Math.max(brand.implicitHeight, identity.implicitHeight)

            Row {
                id: brand
                spacing: Theme.px(6)
                anchors.verticalCenter: parent.verticalCenter
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(21)
                    height: width
                    radius: Theme.px(5)
                    color: Theme.dark ? "transparent" : Theme.darkMenuBg
                    Image {
                        anchors.fill: parent
                        sourceSize: Qt.size(width * 2, height * 2)
                        source: "assets/cybexos.svg"
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Cybex OS" // i18n: untranslated (brand)
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightMedium
                    color: Theme.textHi
                }
            }
            Row {
                id: identity
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.px(6)
                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "lock"
                    size: Theme.iconMedium
                    color: Theme.textMid
                }
                Text {
                    visible: !accountSelect.visible && root.person !== ""
                    width: Math.min(implicitWidth, Math.max(1, content.width - brand.width - Theme.iconMedium - Theme.px(18)))
                    text: I18n.format("Approve as %1", [root.person])
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textMid
                    wrapMode: Text.Wrap
                    horizontalAlignment: Text.AlignRight
                }
            }
        }

        Row {
            width: parent.width
            spacing: root.island && root.cueActive ? Theme.px(22) : Theme.scaled(14)
            transform: Translate { x: root.island ? root.shake : 0 }

            Item {
                id: tile
                width: root.island ? Theme.px(root.cueActive ? 62 : 46) : Theme.scaled(48)
                height: width
                anchors.verticalCenter: parent.verticalCenter

                Rectangle {
                    visible: root.island
                    anchors.fill: parent
                    radius: width / 2
                    color: root.cueActive ? Qt.alpha(root.touchInk, 0.12) : Theme.chip
                    border.width: root.cueActive ? 1 : 0
                    border.color: Qt.alpha(root.touchInk, 0.45)
                    TouchMark {
                        visible: root.cueActive
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Theme.px(40)
                    }
                    Sym {
                        visible: !root.cueActive
                        anchors.centerIn: parent
                        name: root.ask.warn ? "warning" : "lock"
                        size: Theme.iconHero
                        color: root.ask.warn ? Theme.amber : Theme.textHi
                    }
                }

                Rectangle {
                    visible: !root.island
                    anchors.fill: parent
                    radius: root.blockRadius
                    color: root.ask.brand ? Theme.darkMenuBg : root.ask.warn ? Theme.amberBg : Theme.chip
                    border.width: root.ask.brand ? 0 : 1
                    border.color: Theme.stroke

                    Image {
                        anchors.centerIn: parent
                        visible: root.ask.brand
                        width: Math.round(parent.width * 0.8)
                        height: width
                        sourceSize: Qt.size(width * 2, height * 2)
                        source: root.ask.brand ? "assets/cybexos.svg" : ""
                    }
                    Sym {
                        anchors.centerIn: parent
                        visible: !root.ask.brand
                        name: root.ask.glyph
                        size: Theme.scaled(25)
                        color: root.ask.warn ? Theme.amber : Theme.textMid
                    }
                }

                // The lock on the corner, in a ring of the card's own colour.
                Rectangle {
                    visible: !root.island
                    anchors.horizontalCenter: badge.horizontalCenter
                    anchors.verticalCenter: badge.verticalCenter
                    width: badge.width + 6
                    height: width
                    radius: width / 2
                    color: Theme.background
                }
                Rectangle {
                    id: badge
                    visible: !root.island
                    x: tile.width - width + 5
                    y: tile.height - height + 5
                    width: Theme.scaled(22)
                    height: width
                    radius: width / 2
                    color: Theme.accent

                    Sym {
                        anchors.centerIn: parent
                        name: "lock"
                        size: Theme.scaled(13)
                        color: Theme.accentFg
                    }
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - tile.width - parent.spacing
                spacing: 3
                Text {
                    objectName: "polkitTitle"
                    width: parent.width
                    text: root.title
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: root.island ? Theme.type(21) : Theme.typography.heading
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                    wrapMode: Text.Wrap
                }
                Text {
                    objectName: "polkitDetail"
                    visible: !root.island || !root.cueActive || root.ask.message !== "" || root.ask.detail !== ""
                    width: parent.width
                    text: root.detailText()
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: Theme.textMid
                    wrapMode: Text.Wrap
                }
                TouchCue {
                    visible: root.island && root.cueActive
                    width: parent.width
                }
            }
        }

        Column {
            width: parent.width
            spacing: Theme.controlSpacing
            // With a single identity the island already has the entire
            // touch step beside the title. Leave no empty row below it.
            visible: !root.island || !root.cueActive || accountSelect.model.length > 1 || root.statusText() !== ""

            SettingsUi.SettingsSelect {
                id: accountSelect
                objectName: "polkitAccount"
                visible: model.length > 1
                width: parent.width
                maximumWidth: width
                implicitHeight: Theme.scaled(40)
                leftPadding: approveAs.x + approveAs.width + Theme.controlSpacing
                accessibleName: I18n.tr("Approve as")
                model: PolkitHelpers.identityOptions(root.flow ? root.flow.identities : [])
                current: root.flow ? root.flow.identities.indexOf(root.flow.selectedIdentity) : -1
                enabled: !root.finished
                background: Block {
                    color: accountSelect.hovered || accountSelect.popup.visible ? Theme.chipHover : Theme.chip
                    border.width: Theme.focusWidth(accountSelect.activeFocus)
                    border.color: Theme.focusRing
                }
                KeyNavigation.priority: KeyNavigation.BeforeItem
                KeyNavigation.tab: root.responseRequired ? response : cancelButton
                KeyNavigation.backtab: detailsButton
                onPicked: value => {
                    root.clearResponse();
                    root.flow.selectedIdentity = root.flow.identities[value];
                }

                Text {
                    id: approveAs
                    x: Theme.scaled(14)
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("Approve as")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    color: Theme.textFaint
                }
            }

            // Touch first: the reader waits, then hands over to the password.
            Block {
                objectName: "polkitTouch"
                visible: !root.island && root.cueActive
                width: parent.width
                height: touchRow.implicitHeight + Theme.scaled(26)

                Row {
                    id: touchRow
                    x: Theme.scaled(14)
                    width: parent.width - 2 * x
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(14)

                    TouchMark { id: touchMark }
                    TouchCue {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - touchMark.width - parent.spacing
                    }
                }
            }

            // PAM's own question stays readable while it is answered.
            Text {
                visible: !root.asksPassword && !root.cueActive
                width: parent.width
                text: root.prompt
                textFormat: Text.PlainText
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                wrapMode: Text.Wrap
            }

            SettingsUi.SettingsField {
                id: response
                objectName: "polkitResponse"
                visible: !root.cueActive
                width: parent.width
                implicitHeight: Theme.scaled(44)
                enabled: root.responseRequired
                invalid: root.hasError
                leftPadding: Theme.scaled(14)
                rightPadding: root.secret ? revealButton.width + Theme.controlSpacing * 2 : Theme.controlSpacing
                font.pixelSize: Theme.typography.subtitle
                placeholderText: root.asksPassword && !root.checking ? root.prompt : ""
                echoMode: root.secret && !root.revealed ? TextInput.Password : TextInput.Normal
                passwordCharacter: "•"
                passwordMaskDelay: 0
                // Revealing the password must not enable IME learning/prediction.
                inputMethodHints: root.secret
                    ? Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                    : Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                background: Block {
                    color: root.responseRequired ? Theme.chipHover : Theme.chip
                    border.width: 1
                    border.color: response.invalid ? Theme.redText
                        : response.activeFocus ? (root.island ? Island.ink : Theme.accentText) : Theme.stroke
                }
                Accessible.name: root.prompt
                KeyNavigation.priority: KeyNavigation.BeforeItem
                KeyNavigation.tab: revealButton.visible ? revealButton : authenticateButton
                KeyNavigation.backtab: accountSelect.visible ? accountSelect : detailsButton
                Keys.onPressed: event => {
                    root.capsOn = event.key === Qt.Key_CapsLock ? !root.capsOn
                        : PolkitHelpers.capsLock(event.text, (event.modifiers & Qt.ShiftModifier) !== 0, root.capsOn);
                }
                onAccepted: root.submit()

                // What was sent, as dots: the field itself is already empty.
                Text {
                    x: response.leftPadding
                    width: response.width - x - response.rightPadding
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.checking
                    text: "•".repeat(root.submitted)
                    font: response.font
                    color: Theme.textFaint
                    clip: true
                    Accessible.ignored: true
                }

                SettingsUi.SettingsAction {
                    id: revealButton
                    objectName: "polkitReveal"
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.controlSpacing
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.secret && response.text !== ""
                    compact: true
                    text: root.revealed ? I18n.tr("Hide password") : I18n.tr("Show password")
                    glyph: root.revealed ? "visibility_off" : "visibility"
                    KeyNavigation.priority: KeyNavigation.BeforeItem
                    KeyNavigation.tab: authenticateButton
                    KeyNavigation.backtab: response
                    onTriggered: {
                        root.revealed = !root.revealed;
                        response.forceActiveFocus();
                    }
                }
            }

            Note {
                objectName: "polkitStatus"
                x: 2
                width: parent.width - x
                text: root.statusText()
                ink: root.hasError ? Theme.redText : Theme.textMid
            }
            Note {
                x: 2
                width: parent.width - x
                text: root.capsOn && root.secret && root.responseRequired ? I18n.tr("Caps Lock is on") : ""
                glyph: "warning"
                ink: Theme.amber
            }
        }

        Item {
            width: parent.width
            readonly property bool stacked: detailsButton.width + actions.width + Theme.controlSpacing > width
            height: actions.height + (stacked ? detailsButton.height + Theme.controlSpacing : 0)

            DialogAction {
                id: detailsButton
                objectName: "polkitDetails"
                x: -Theme.controlSpacing
                text: I18n.tr("Details")
                glyph: root.detailsOpen ? "expand_less" : "expand_more"
                glyphAfter: true
                labelInk: Theme.textFaint
                Accessible.description: root.detailsOpen ? I18n.tr("Hide details") : I18n.tr("Show details")
                KeyNavigation.priority: KeyNavigation.BeforeItem
                KeyNavigation.tab: accountSelect.visible ? accountSelect
                    : root.responseRequired ? response : cancelButton
                KeyNavigation.backtab: cancelButton
                onTriggered: root.detailsOpen = !root.detailsOpen
            }

            Row {
                id: actions
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: Theme.controlSpacing

                DialogAction {
                    id: cancelButton
                    objectName: "polkitCancel"
                    text: I18n.tr("Cancel")
                    secondary: true
                    labelInk: enabled ? Theme.textHi : Theme.textDisabled
                    enabled: !root.finished
                    KeyNavigation.priority: KeyNavigation.BeforeItem
                    KeyNavigation.tab: detailsButton
                    KeyNavigation.backtab: root.responseRequired ? authenticateButton
                        : accountSelect.visible ? accountSelect : detailsButton
                    onTriggered: root.cancel()
                }

                DialogAction {
                    id: authenticateButton
                    objectName: "polkitSubmit"
                    visible: !root.cueActive
                    text: root.checking ? I18n.tr("Checking…") : I18n.tr(root.ask.verb)
                    glyph: root.checking ? "progress_activity" : ""
                    color: enabled ? (root.island ? Island.ink : Theme.accent) : Theme.chip
                    labelInk: enabled ? (root.island ? Island.inkForeground : Theme.textOnAccent)
                        : root.checking ? Theme.textMid : Theme.textDisabled
                    primary: true
                    enabled: root.responseRequired
                    KeyNavigation.priority: KeyNavigation.BeforeItem
                    KeyNavigation.tab: cancelButton
                    KeyNavigation.backtab: revealButton.visible ? revealButton : response
                    onTriggered: root.submit()
                }
            }
        }

        // The technical side, for who wants to check: the asking program's own
        // sentence, polkit's name for the request and the account that answers.
        Block {
            objectName: "polkitFacts"
            visible: root.detailsOpen
            width: parent.width
            height: facts.implicitHeight + Theme.scaled(24)
            // Recessed into the card, which is already the deepest surface.
            color: Theme.dark ? Qt.rgba(0, 0, 0, 0.3) : Theme.well

            Column {
                id: facts
                x: Theme.scaled(14)
                y: Theme.scaled(12)
                width: parent.width - 2 * x
                spacing: Theme.scaled(6)

                Repeater {
                    model: root.detailsOpen && root.flow ? [
                        { label: I18n.tr("Message"), value: root.flow.message || "—" },
                        { label: I18n.tr("Request"), value: root.flow.actionId },
                        { label: I18n.tr("Account"), value: PolkitHelpers.login(root.flow.selectedIdentity) }
                    ] : []
                    delegate: Row {
                        id: fact
                        required property var modelData
                        width: facts.width
                        spacing: Theme.scaled(14)

                        Text {
                            id: factLabel
                            width: Theme.scaled(54, Theme.typeScale)
                            text: fact.modelData.label
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.caption
                            color: Theme.textFaint
                        }
                        Text {
                            width: fact.width - factLabel.width - fact.spacing
                            text: fact.modelData.value
                            textFormat: Text.PlainText
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.typography.caption
                            color: Theme.textMid
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }
                }
            }
        }
    }
}
