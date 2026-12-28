pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// A conversation opened from the list, with all its questions and answers
// (AssistantExchange), the newest at the foot where reading resumes. Only the
// answers in view (and some around them) are built: the list starts at the
// newest and runs from the bottom up, so a long conversation opens with its
// last few answers laid out and earlier ones arrive as it is scrolled back.
// Hidden, it holds no answers at all.
Item {
    id: root

    property real viewport: implicitHeight
    property string stepsOf: ""
    readonly property var turns: Assistant.thread ? Assistant.thread.turns || [] : []
    signal stepsRequested(var turn)
    signal edited()

    objectName: "assistantThread"
    // The answers' height, taken up once the list has laid them out: laid
    // out from the bottom, the list places them by its own height, so a
    // height bound straight to its content height fed back into itself.
    property real fit: 0
    implicitHeight: turns.length > 0 ? fit : 0
    height: viewport

    ListView {
        id: list
        objectName: "assistantThreadList"
        width: root.width
        height: root.viewport
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height + 1
        verticalLayoutDirection: ListView.BottomToTop
        spacing: Theme.scaled(14)
        cacheBuffer: 400
        model: root.visible ? root.turns.slice().reverse() : []
        // The latest answer is where reading resumes. Once the change has
        // settled: positioning lays the list out, which changes its content
        // height, which its height follows.
        function settle() {
            positionViewAtBeginning();
        }
        function measure() {
            root.fit = contentHeight;
        }
        onContentHeightChanged: Qt.callLater(measure)
        onHeightChanged: Qt.callLater(settle)
        onCountChanged: Qt.callLater(settle)

        delegate: AssistantExchange {
            id: exchange
            required property var modelData
            required property int index
            width: list.width
            turn: modelData
            agent: Assistant.thread ? Assistant.thread.agent || "" : ""
            // The list runs from the bottom up, newest first.
            latest: index === 0
            resumable: Assistant.thread !== null && Assistant.thread.resumable === true
            stepsOf: root.stepsOf
            onStepsRequested: turn => root.stepsRequested(turn)
            onRetried: Assistant.retry(modelData)
            onEdited: {
                Assistant.editQuestion(modelData);
                root.edited();
            }
        }
    }
}
