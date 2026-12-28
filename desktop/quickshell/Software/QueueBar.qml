pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Popovers"

// What you added, floating over the page's foot, and then the one system
// change it becomes: checked (nothing compiles), prepared by the supervised
// worker, installed after authorization with the current system kept as a
// fallback, then opened. Its main button is the only one that installs apps
// from NixOS: Add only puts one here (AppAction).
FloatCard {
    id: root

    readonly property string phase: Software.phase
    readonly property bool flight: Software.flowActive
    readonly property var rows: {
        if (!flight)
            return Software.queue;
        if (Software.flowItems.length > 0)
            return Software.flowItems;
        const change = Software.flowChange;
        return change.installs.map(name => Software.item(name, "install"))
            .concat(change.removals.map(name => Software.item(name, "remove")));
    }
    readonly property var installs: Helpers.installs(rows)
    readonly property var removals: Helpers.removals(rows)
    readonly property var queueState: Software.queueState
    readonly property string installNames: named(installs)
    readonly property string removeNames: named(removals)
    readonly property string names: named(rows)
    readonly property var openable: installs.map(row => Software.appsByAttribute[row.attribute])
        .filter(app => !!app && Software.canOpenApp(app))
    readonly property var progress: Software.preparation
    readonly property string blocked: Software.blockReason
    // A failure in plain words: the worker's own message stays behind
    // Details (Software Update), never the headline (2026-11-24 review).
    readonly property string failureKind: Helpers.failureKind(Software.failure)
    readonly property bool confirming: phase === "ready"
    readonly property bool busy: ["checking", "authorizing", "preparing", "installing"].includes(phase)
        || (phase === "ready" && Updates.requestPending)

    // One app by its name; more of them by how many, as their icons say which.
    function counted(items) {
        return items.length === 1 ? items[0].name : I18n.format("%1 apps", [items.length]);
    }
    function named(items) {
        const all = items.map(item => item.name);
        return all.length < 2 ? all.join("") : I18n.format("%1 and %2", [all.slice(0, -1).join(", "), all[all.length - 1]]);
    }

    function lead() {
        switch (phase) {
        case "checking":
            return I18n.format("Checking %1", [names]);
        case "blocked":
            return I18n.tr("Some apps can't be installed yet");
        case "authorizing":
            return I18n.tr("Waiting for your password");
        case "preparing":
            // A change adopted from elsewhere names its apps only once built.
            return names !== "" ? I18n.format("Getting %1 ready", [names]) : I18n.tr("Getting your change ready");
        case "ready":
            if (names === "")
                return I18n.tr("Your change is ready");
            return removals.length === 0 ? (installs.length === 1 ? I18n.format("%1 is ready to install", [names])
                    : I18n.format("%1 are ready to install", [names]))
                : installs.length === 0 ? I18n.format("Ready to remove %1", [names])
                : I18n.format("Ready to install %1 and remove %2", [installNames, removeNames]);
        case "installing":
            return names === "" ? I18n.tr("Installing your change")
                : installs.length > 0 ? I18n.format("Installing %1", [installNames]) : I18n.format("Removing %1", [removeNames]);
        case "done":
            return names === "" || (installs.length > 0 && removals.length > 0) ? I18n.tr("Your changes are in")
                : installs.length === 1 ? I18n.format("%1 is here", [names])
                : installs.length > 1 ? I18n.format("%1 are here", [names])
                : removals.length === 1 ? I18n.format("%1 is gone", [names]) : I18n.format("%1 are gone", [names]);
        case "failed":
            // By the apps' own names, as the list shows them.
            if (names === "")
                return I18n.tr("The change couldn't be installed");
            if (removals.length === 0)
                return failureKind === "download" ? I18n.format("Couldn't download %1", [names])
                    : I18n.format("Couldn't install %1", [names]);
            return installs.length === 0 ? I18n.format("Couldn't remove %1", [names])
                : I18n.tr("Your changes couldn't be applied");
        }
        return removals.length === 0 ? counted(installs)
            : installs.length === 0 ? I18n.format("Remove %1", [counted(removals)])
            : I18n.format("Add %1, remove %2", [counted(installs), counted(removals)]);
    }

    function detail() {
        switch (phase) {
        case "checking":
            return I18n.tr("Making sure that everything is ready to use.");
        case "blocked": {
            const stuck = queueState.blocked.map(name => (Software.appsByAttribute[name] || {}).name || name).join(", ");
            return I18n.format("NixOS hasn't finished building %1 yet. Try again after the next update.", [stuck]);
        }
        case "authorizing":
            return I18n.tr("A change to the system asks for it.");
        case "preparing":
            return progress.fraction >= 0
                ? I18n.format("%1 of %2", [Helpers.size(progress.done) || "0 kB", Helpers.size(progress.expected)])
                : I18n.tr("Downloading and checking. Keep looking around.");
        case "ready":
            return Updates.requestFailure || I18n.tr("Downloaded and checked. Your current system stays as a fallback.");
        case "installing":
            return I18n.tr("This takes a moment. Keep your computer on.");
        case "done":
            return installs.length > 0
                ? I18n.tr("In the launcher, and right here. Restart when it suits you: until then your previous system stays the default.")
                : I18n.tr("Restart when it suits you: until then your previous system stays the default.");
        case "failed":
            return failureKind === "download" ? I18n.tr("Check your internet connection and try again. Nothing on your computer was changed.")
                : failureKind === "space" ? I18n.tr("There isn't enough free disk space. Free some up and try again. Nothing on your computer was changed.")
                : failureKind === "cancelled" ? I18n.tr("Authorisation was cancelled. Nothing on your computer was changed.")
                // A request refused before the worker took it never reaches
                // Software Update's details, so its reason stays here.
                : !Software.owned && Software.failure !== "" ? Software.failure
                : I18n.tr("Nothing on your computer was changed. Details shows what went wrong.");
        }
        if (blocked === "restart")
            return I18n.tr("Restart your computer first, to finish the last system change.");
        if (blocked === "busy")
            return I18n.tr("Another system change is being prepared. This can go in when it's done.");
        if (blocked === "pending")
            return I18n.tr("A system change is waiting in Software Update. Install or discard it first.");
        if (blocked === "unavailable")
            return I18n.tr("Apps can be installed once Cybex OS is installed on this computer.");
        if (Software.flowError !== "")
            return Software.flowError;
        if (queueState.state === "blocked")
            return I18n.tr("Some of these can't be installed yet: NixOS hasn't finished building them.");
        if (installs.length === 0)
            return I18n.tr("Your current system stays as a fallback.");
        // "Ready to use" only once every one of them was checked.
        const size = Helpers.size(queueState.downloadBytes);
        if (queueState.state === "checking")
            return size !== "" ? I18n.format("About %1. Checking that it's ready to use…", [size])
                : I18n.tr("Checking that it's ready to use…");
        if (queueState.vendor > 0)
            return size !== "" ? I18n.format("%1, and what comes from the makers themselves. Keep looking around.", [size])
                : I18n.tr("Comes straight from the maker. Keep looking around.");
        return size !== "" ? I18n.format("%1, ready to use. Keep looking around.", [size])
            : I18n.tr("Nothing to download, ready to use. Keep looking around.");
    }

    readonly property bool problem: phase === "failed" || phase === "blocked"
        || (phase === "idle" && (Software.flowError !== "" || blocked !== "" || queueState.state === "blocked"))
        || (phase === "ready" && Updates.requestFailure !== "")
    readonly property bool shown: rows.length > 0 || phase !== "idle" || Software.flowError !== ""

    objectName: "softwareQueueBar"
    // A job's picker has an answer of its own there.
    visible: shown && Software.picker === ""
    // With large text the buttons go under the words.
    readonly property bool tight: width - copy.x - buttons.width < Theme.scaled(230)
    height: (tight ? copy.implicitHeight + Theme.controlSpacing + buttons.height
        : Math.max(buttons.height, copy.implicitHeight, Theme.scaled(31))) + Theme.scaled(17)
    Accessible.role: Accessible.StatusBar
    Accessible.name: lead()
    Accessible.description: detail()

    // It comes up from the window's foot.
    transform: Translate { id: rise }
    onShownChanged: if (shown) arrive.restart()
    ParallelAnimation {
        id: arrive
        NumberAnimation {
            target: rise
            property: "y"
            from: Theme.reducedMotion ? 0 : Theme.scaled(77)
            to: 0
            duration: Theme.panelMotionDuration
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.panelFadeDuration
        }
    }

    Row {
        id: stack
        x: Theme.scaled(11)
        anchors.verticalCenter: copy.verticalCenter
        spacing: -Theme.scaled(10)
        Repeater {
            model: root.rows.slice(0, 3)
            delegate: Item {
                id: chip
                required property var modelData
                width: Theme.scaled(29)
                height: width
                AppIcon {
                    app: Software.appsByAttribute[chip.modelData.attribute] || null
                    name: chip.modelData.name || ""
                    size: parent.width
                }
                Rectangle {
                    visible: chip.modelData.action === "remove"
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: -Theme.scaled(2)
                    width: Theme.scaled(14)
                    height: width
                    radius: width / 2
                    color: "#c23b3b"
                    Sym {
                        anchors.centerIn: parent
                        name: "minus"
                        size: Theme.iconTiny
                        color: "#ffffff"
                    }
                }
            }
        }
    }

    Column {
        id: copy
        x: stack.x + stack.width + (stack.width > 0 ? Theme.scaled(10) : 0)
        y: root.tight ? Theme.scaled(8.5) : (root.height - implicitHeight) / 2
        width: (root.tight ? root.width : buttons.x) - x - Theme.scaled(10)
        Row {
            width: parent.width
            spacing: Theme.scaled(6)
            Spinner {
                visible: root.busy
                anchors.verticalCenter: title.verticalCenter
                color: Theme.accentText
            }
            Sym {
                visible: !root.busy && (root.phase === "done" || root.problem)
                anchors.verticalCenter: title.verticalCenter
                name: root.problem ? "alert-triangle" : "circle-check"
                size: Theme.iconSmall
                color: root.problem ? Theme.amber : Theme.ok
            }
            Text {
                id: title
                objectName: "softwareQueueTitle"
                width: parent.width - x
                text: root.lead()
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.ignored: true
            }
        }
        Text {
            objectName: "softwareQueueDetail"
            width: parent.width
            text: root.detail()
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
            color: root.phase === "failed" || (root.phase === "idle" && root.blocked === "" && Software.flowError !== "") ? Theme.redText
                : root.problem ? Theme.amber : Theme.textMid
            Accessible.ignored: true
        }
        Item {
            id: bar
            objectName: "softwareQueueProgress"
            visible: root.phase === "preparing" || root.phase === "installing"
            width: parent.width
            height: Theme.scaled(13)
            ProgressLine {
                id: track
                readonly property bool measured: root.phase === "preparing" && root.progress.fraction >= 0
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.scaled(1)
                width: parent.width
                height: Theme.scaled(6)
                clip: true
                value: measured ? root.progress.fraction : 0
                accessibleName: I18n.tr("Progress")

                // Nobody knows how far: a short sweep, only while open and
                // moving is allowed (Software Update's matches it).
                Rectangle {
                    visible: !track.measured
                    width: parent.width * 0.3
                    height: parent.height
                    radius: parent.radius
                    color: Theme.accent
                    x: sweep.running ? sweep.position * (parent.width * 1.3) - width : 0
                }
                NumberAnimation {
                    id: sweep
                    property real position: 0
                    target: sweep
                    property: "position"
                    from: 0
                    to: 1
                    duration: Theme.sweep
                    loops: Animation.Infinite
                    running: !track.measured && bar.visible && Software.open && !Theme.reducedMotion
                }
            }
        }
    }

    Row {
        id: buttons
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8.5)
        y: root.tight ? root.height - height - Theme.scaled(8.5) : (root.height - height) / 2
        spacing: Theme.scaled(5)

        SoftwareButton {
            anchors.verticalCenter: parent.verticalCenter
            objectName: "softwareQueueClear"
            visible: root.phase === "idle" || root.phase === "blocked"
            quiet: true
            text: I18n.tr("Clear")
            onTriggered: Software.clearQueue()
        }
        SoftwareButton {
            anchors.verticalCenter: parent.verticalCenter
            objectName: "softwareQueueDetails"
            visible: ["preparing", "installing", "failed"].includes(root.phase)
                || (root.phase === "idle" && ["busy", "pending", "restart"].includes(root.blocked))
            quiet: true
            text: root.phase === "idle" ? I18n.tr("Software Update") : I18n.tr("Details")
            onTriggered: Software.openSoftwareUpdate()
        }
        SoftwareButton {
            anchors.verticalCenter: parent.verticalCenter
            objectName: "softwareQueueCancel"
            visible: root.phase === "ready"
            quiet: true
            enabled: !Updates.requestPending && Updates.actions.discard
            text: I18n.tr("Cancel")
            accessibleName: I18n.tr("Cancel this change")
            onTriggered: Software.cancelChange()
        }
        SoftwareButton {
            anchors.verticalCenter: parent.verticalCenter
            objectName: "softwareQueueDismiss"
            visible: root.phase === "done" || root.phase === "failed"
            quiet: true
            text: root.phase === "done" ? I18n.tr("Fine") : I18n.tr("Not now")
            onTriggered: Software.dismiss()
        }
        SoftwareButton {
            anchors.verticalCenter: parent.verticalCenter
            objectName: "softwareQueuePrimary"
            visible: root.phase !== "checking" && root.phase !== "authorizing" && root.phase !== "preparing"
                && root.phase !== "installing" && !(root.phase === "done" && root.openable.length === 0)
            big: true
            leads: true
            glyph: root.confirming ? "lock" : ""
            busy: root.phase === "ready" && Updates.requestPending
            enabled: root.phase === "idle" ? root.blocked === "" && Software.loaded && root.queueState.state !== "blocked"
                : root.phase === "ready" ? !Updates.requestPending && Updates.actions.apply
                : true
            text: root.phase === "blocked" ? (root.queueState.installs > root.queueState.blocked.length || root.queueState.removals > 0
                    ? I18n.tr("Install the others") : I18n.tr("Take them off"))
                : root.phase === "ready" ? (Updates.requestPending ? I18n.tr("Waiting for your password")
                    : root.installs.length === 0 && root.removals.length > 0 ? I18n.tr("Remove now") : I18n.tr("Install now"))
                : root.phase === "done" ? I18n.format("Open %1", [root.openable.length > 0 ? root.openable[0].name : ""])
                : root.phase === "failed" ? I18n.tr("Try again")
                : root.removals.length === 0 ? I18n.tr("Install")
                : root.installs.length === 0 ? I18n.tr("Remove") : I18n.tr("Apply")
            onTriggered: {
                if (root.phase === "blocked") {
                    const others = root.queueState.installs > root.queueState.blocked.length || root.queueState.removals > 0;
                    Software.dropBlocked();
                    if (others)
                        Software.install();
                } else if (root.phase === "ready") {
                    Software.confirm();
                } else if (root.phase === "done") {
                    Software.openApplication(root.openable[0]);
                } else if (root.phase === "failed") {
                    Software.retry();
                } else {
                    Software.install();
                }
            }
        }
    }
}
