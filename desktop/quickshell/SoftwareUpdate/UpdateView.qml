pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Panes"
import "../Popovers"
import "../Popovers/Drawer"

// The Software Update app's content: a first line that says where things
// stand, what there is to know on tiles under it, and the answers at its
// foot. It says how high it wants to be (`implicitHeight`) and the window
// follows; where the screen is too short, the middle scrolls while the first
// line and the foot stay.
Item {
    id: root

    property var service: Updates
    readonly property string page: service.page
    readonly property string problem: service.problem
    readonly property var deployment: service.deployment
    readonly property var firmware: status.firmware
    readonly property bool whatsNew: service.whatsNew !== null
    readonly property bool review: page === "ready" && !whatsNew
    readonly property var current: Object.assign({}, status.current, { body: status.body })
    // The updater's own explanation is out.
    property bool problemDetails: false
    readonly property bool explains: ["problem", "waiting", "held"].includes(page)
        || (page === "confirm" && service.error !== "")

    readonly property real inset: Theme.scaled(10)
    readonly property real wide: Math.min(width - inset * 2, Theme.scaled(560))
    readonly property Item sheet: whatsNew ? news : review ? ready : statusPage
    // Read from outside the scroll view they are in.
    readonly property var held: [ready]
    // What stays put, around what may scroll.
    readonly property real frame: inset + head.implicitHeight + Theme.scaled(1) + (foot.visible ? foot.implicitHeight : 0)
    // Between the last tile and the foot, or the window's edge.
    readonly property real sheetEnd: sheet.implicitHeight > 0 ? inset : 0

    implicitHeight: Math.ceil(frame + sheet.implicitHeight + sheetEnd)

    onPageChanged: {
        problemDetails = false;
        flick.contentY = 0;
    }
    onWhatsNewChanged: flick.contentY = 0

    UpdateStatus {
        id: status
        service: root.service
    }

    PanelHead {
        id: head
        objectName: "updateStatusIcon"
        readonly property string tone: root.whatsNew ? "accent" : root.review ? "ok" : status.current.tone
        x: Math.round((root.width - width) / 2)
        y: root.inset
        width: root.wide
        lines: 2
        still: true
        glyph: root.whatsNew ? "sparkles" : Helpers.statusIcon(root.page, root.problem,
            Helpers.confirmFailed(root.deployment.state, root.deployment.request))
        tint: root.whatsNew ? "#874fc5" : status.tints[tone]
        title: root.whatsNew ? I18n.format("What's new in Cybex OS %1", [root.service.whatsNew.version])
            : root.review ? ready.title : status.current.title
        detail: root.whatsNew ? I18n.tr("Everything in the release notes")
            : root.review ? ready.detail : status.current.detail
        closeButton.objectName: "updateClose"
        onClosed: root.service.close()

        HeadButton {
            objectName: "updateBack"
            visible: root.whatsNew
            glyph: "arrow-left"
            accessibleName: I18n.tr("Back to the update status")
            onClicked: root.service.closeWhatsNew()
        }
        // Asked for, so it asks every source again; a newer Cybex OS release
        // then shows on the review.
        HeadButton {
            objectName: "updateCheck"
            visible: !root.whatsNew && ["current", "ready"].includes(root.page)
            glyph: "refresh"
            accessibleName: root.service.busy ? I18n.tr("Checking now…") : I18n.tr("Check again")
            enabled: !root.service.busy && !root.service.requestPending
            onClicked: { root.service.refreshStatus(); root.service.check(true); }
        }
    }

    Flickable {
        id: flick
        anchors.top: head.bottom
        anchors.topMargin: Theme.scaled(1)
        anchors.bottom: foot.visible ? foot.top : parent.bottom
        width: parent.width
        contentWidth: width
        contentHeight: root.sheet.implicitHeight + root.sheetEnd
        interactive: contentHeight > height + 1
        clip: interactive
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick

        StatusPage {
            id: statusPage
            x: Math.round((flick.width - width) / 2)
            width: root.wide
            visible: !root.review && !root.whatsNew
            service: root.service
            status: status
            details: root.problemDetails && root.explains
        }
        ReadyPage {
            id: ready
            x: Math.round((flick.width - width) / 2)
            width: root.wide
            visible: root.review
            service: root.service
        }
        WhatsNewPage {
            id: news
            x: Math.round((flick.width - width) / 2)
            width: root.wide
            visible: root.whatsNew
            release: root.service.whatsNew || ({ version: "", notes: "", components: [] })
        }
    }

    ScrollChrome {
        anchors.fill: flick
        target: flick
        edgeColor: Theme.appSurface
    }

    // What has the keyboard is in view, also where the middle scrolls.
    readonly property Item focused: Window.activeFocusItem
    onFocusedChanged: {
        if (!flick.interactive || !focused)
            return;
        for (let item = focused; item; item = item.parent) {
            if (item === flick.contentItem) {
                const top = focused.mapToItem(flick.contentItem, 0, 0).y;
                flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height,
                    Math.max(top + focused.height + inset - flick.height, Math.min(flick.contentY, top - inset))));
                return;
            }
        }
    }
    Keys.onPressed: event => {
        const step = { [Qt.Key_Down]: 0.15, [Qt.Key_Up]: -0.15, [Qt.Key_PageDown]: 0.9, [Qt.Key_PageUp]: -0.9 }[event.key];
        if (step === undefined || !flick.interactive)
            return;
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + step * flick.height));
        event.accepted = true;
    }

    readonly property string note: {
        if (service.requestFailure !== "" && !["problem", "confirm"].includes(page))
            return service.requestFailure;
        switch (page) {
        case "available":
            return I18n.tr("You can keep working.");
        case "preparing": {
            const minutes = Math.floor((deployment.elapsedSeconds || 0) / 60);
            return minutes < 1 ? I18n.tr("Just started") : minutes === 1 ? I18n.tr("One minute so far")
                : I18n.format("%1 minutes so far", [minutes]);
        }
        case "installing":
            return deployment.state === "firmware" || service.restartToInstall ? ""
                : I18n.tr("The desktop may restart for a moment. This window comes back by itself.");
        case "ready":
            return ready.firmwareOnly ? I18n.tr("Keep your computer on, and do what your devices ask for.")
                : service.restartToInstall && ready.update
                ? I18n.tr("It starts at your next restart. The version you have now is kept, and you're back on it if the new one doesn't start.")
                : I18n.tr("The version you have now is kept. If the new one doesn't start, you're back on it.");
        }
        return "";
    }

    // Only where there is something to say or to answer.
    UpdateFoot {
        id: foot
        x: Math.round((root.width - width) / 2)
        width: root.width
        y: root.height - height
        visible: !root.whatsNew && (root.note !== "" || !["checking", "current", "installing", "finishing", "recovering", "unavailable"].includes(root.page))
        glyph: root.review && !ready.firmwareOnly && root.service.requestFailure === "" ? "arrow-back-up" : ""
        text: root.note
        ink: root.service.requestFailure !== "" ? Theme.redText : Theme.textDim

        // Something went wrong: Ask Cybex can explain it, with what Software
        // Update knows attached (docs/assistant.md).
        PaneButton {
            objectName: "updateAskCybex"
            visible: root.page === "problem" && Assistant.canAsk
            glyph: "assistant"
            label: I18n.tr("Ask")
            accessibleName: I18n.tr("Ask Cybex about this")
            onTriggered: {
                root.service.close();
                Assistant.askAboutUpdate();
            }
        }
        PaneButton {
            objectName: "updateDetails"
            visible: root.explains
            label: root.problemDetails ? I18n.tr("Hide details") : I18n.tr("Details")
            onTriggered: root.problemDetails = !root.problemDetails
        }
        // The build log, for those who want it; closing the window already
        // leaves preparation running.
        PaneButton {
            objectName: "updateBuildLog"
            visible: root.page === "preparing" && !!root.deployment.transaction
            label: I18n.tr("Details")
            accessibleName: I18n.tr("Open the build log")
            onTriggered: root.service.openLog()
        }
        PaneButton {
            objectName: "updateDismiss"
            visible: root.page === "problem" && root.service.actions.discard && root.problem !== "rolled-back"
            label: root.problem === "stale" ? I18n.tr("Discard") : I18n.tr("Dismiss")
            onTriggered: root.service.discard()
        }
        PaneButton {
            objectName: "updateLater"
            visible: ["available", "ready", "restart"].includes(root.page)
            label: I18n.tr("Later")
            onTriggered: root.service.close()
        }
        PaneButton {
            objectName: "updateGoBack"
            visible: root.page === "confirm"
            label: I18n.tr("Go back")
            accessibleName: I18n.tr("Go back to the version before")
            enabled: root.service.actions.rollback && !root.service.requestPending
            onTriggered: root.service.rollback()
        }
        PaneButton {
            objectName: "updatePrimary"
            visible: ["available", "waiting", "held", "ready", "restart", "confirm", "problem"].includes(root.page)
            primary: true
            enabled: !(root.service.requestPending && !(root.page === "problem" && ["check", "status"].includes(root.problem)))
                && (root.page === "held" ? !root.service.busy
                : root.page === "ready" ? root.service.actions.apply
                : root.page === "restart" ? !root.service.runActive
                : root.page === "confirm" ? root.service.actions.confirm
                : root.page !== "problem" ? root.service.actions.prepare
                : root.problem === "check" ? !root.service.busy
                : root.problem === "rolled-back" ? root.service.actions.discard
                : root.problem === "recovery-failed" ? root.service.actions.rollback
                : root.problem === "status" ? true
                : root.service.actions.prepare)
            label: root.service.requestPending ? I18n.tr("Waiting for you…")
                : root.page === "available" ? I18n.tr("Get it ready")
                : ["waiting", "held"].includes(root.page) ? I18n.tr("Check again")
                : root.page === "ready" ? (ready.update ? I18n.tr("Install") : I18n.tr("Apply"))
                : root.page === "restart" ? (root.firmware.needsShutdown ? I18n.tr("Shut down now") : I18n.tr("Restart now"))
                : root.page === "confirm" ? I18n.tr("Keep this version")
                : root.problem === "rolled-back" ? I18n.tr("OK")
                : root.problem === "stale" ? I18n.tr("Get it ready again")
                : root.service.wentBack ? I18n.tr("Allow once more")
                : I18n.tr("Try again")
            onTriggered: root.answer()
        }
    }

    function answer() {
        if (page === "restart") {
            if (firmware.needsShutdown) Session.shutdown();
            else Session.reboot();
        } else if (page === "ready") service.apply();
        else if (page === "confirm") service.confirm();
        else if (page === "held") service.retryHold();
        else if (page !== "problem") service.prepare();
        else if (problem === "check") { service.refreshStatus(); service.check(true); }
        else if (problem === "rolled-back") service.discard();
        else if (problem === "recovery-failed") service.rollback();
        else if (problem === "status") service.refreshStatus();
        else if (service.wentBack) service.allowAgain();
        else service.prepare();
    }
}
