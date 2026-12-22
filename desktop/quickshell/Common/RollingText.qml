pragma ComponentBehavior: Bound
import QtQuick
import "RollHelpers.js" as RollHelpers

// A number of which only the digits that change move: the old one rolls out
// and the new one in, up when the number grows and down when it shrinks, the
// last digit first. For readings that change now and then: the time, a level,
// a temperature. While a key is held or a slider dragged the number changes
// faster than it could roll, and is simply there.
//
// At rest it is one plain Text; the parts that roll exist only while they do,
// and move on the render thread.
Item {
    id: root

    property string text: ""
    property alias font: still.font
    property alias color: still.color
    property int horizontalAlignment: Text.AlignLeft
    // 1 always rolls up, as a clock does; 0 follows the number.
    property int way: 0
    property int length: Theme.steady
    property bool animateChange: true

    implicitWidth: still.implicitWidth
    implicitHeight: still.implicitHeight
    baselineOffset: still.baselineOffset
    Accessible.role: Accessible.StaticText
    Accessible.name: text

    property bool made: false
    property double changedAt: 0
    // What rolls now: RollHelpers.cells(), or null.
    property var rolling: null
    property int turn: 1

    Component.onCompleted: {
        still.text = text;
        made = true;
    }

    onTextChanged: {
        if (!made)
            return;
        const before = still.text;
        const now = Date.now();
        const calm = now - changedAt > length;
        changedAt = now;
        rolling = null;
        still.text = text;
        if (animateChange && calm && visible && !Theme.reducedMotion) {
            turn = way || RollHelpers.way(before, text);
            rolling = RollHelpers.cells(before, text);
        }
    }

    Text {
        id: still
        x: root.horizontalAlignment === Text.AlignRight ? root.width - implicitWidth
            : root.horizontalAlignment === Text.AlignHCenter ? (root.width - implicitWidth) / 2 : 0
        visible: root.rolling === null
        textFormat: Text.PlainText
        Accessible.ignored: true
    }

    FontMetrics {
        id: metrics
        font: still.font
    }

    Loader {
        active: root.rolling !== null
        x: still.x

        sourceComponent: Item {
            id: drum

            // From one digit to the next, last to first.
            readonly property int stagger: Theme.quick / 3
            readonly property real travel: still.implicitHeight * 0.6

            Timer {
                interval: root.length + drum.stagger * root.rolling.length
                running: true
                onTriggered: root.rolling = null
            }

            Repeater {
                model: root.rolling

                delegate: Item {
                    id: cell

                    required property var modelData
                    required property int index
                    readonly property bool turns: modelData.before !== modelData.after
                    x: modelData.at >= 0 ? metrics.advanceWidth(still.text.slice(0, modelData.at))
                        : modelData.at * metrics.advanceWidth(modelData.before)

                    Text {
                        id: arriving
                        text: cell.modelData.after
                        textFormat: Text.PlainText
                        font: still.font
                        color: still.color
                        opacity: cell.turns ? 0 : 1
                        Accessible.ignored: true
                    }

                    Text {
                        id: leaving
                        visible: cell.turns
                        text: cell.modelData.before
                        textFormat: Text.PlainText
                        font: still.font
                        color: still.color
                        Accessible.ignored: true
                    }

                    SequentialAnimation {
                        running: cell.turns

                        PauseAnimation { duration: drum.stagger * (root.rolling.length - 1 - cell.index) }
                        ParallelAnimation {
                            YAnimator {
                                target: leaving
                                from: 0
                                to: -drum.travel * root.turn
                                duration: root.length
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Theme.easeOutCurve
                            }
                            OpacityAnimator { target: leaving; from: 1; to: 0; duration: Theme.brief; easing.type: Easing.OutQuad }
                            YAnimator {
                                target: arriving
                                from: drum.travel * root.turn
                                to: 0
                                duration: root.length
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Theme.easeOutCurve
                            }
                            OpacityAnimator { target: arriving; from: 0; to: 1; duration: Theme.brief; easing.type: Easing.OutQuad }
                        }
                    }
                }
            }
        }
    }
}
