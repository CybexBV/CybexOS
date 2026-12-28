pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "Common" as Common

// tests/shell-motion.py overlays this file on a private copy of the shell and
// runs it in the real `qs` engine, offscreen and with movement on: the pieces
// the shell's movements are made of, each sent on, back and away halfway.
// With CYBEXOS_MOTION_PICTURES it keeps a picture of the steps that say `look`.
ShellRoot {
    id: root

    property bool failed: false
    readonly property string pictures: Quickshell.env("CYBEXOS_MOTION_PICTURES") || ""

    function check(condition, message) {
        if (condition)
            return;
        failed = true;
        console.error("MOTION_FAIL " + message);
    }

    function near(value, wanted, by, message) {
        check(Math.abs(value - wanted) <= by, message + ": " + value + ", wanted " + wanted);
    }

    function look(item, name) {
        if (pictures !== "")
            item.grabToImage(result => result.saveToFile(pictures + "/" + name + ".png"));
    }

    // Each part yields how many milliseconds to wait before it goes on.
    function* parts() {
        yield* springs();
        yield* surfaces();
        yield* numbers();
    }

    // ---- Spring ---------------------------------------------------------
    property var trail: []

    function* springs() {
        check(mark.value === 40, "a spring starts in its place");
        trail = [];
        mark.to = 640;
        check(mark.value === 40 && mark.moving, "it sets off from where it is");
        yield 70;
        const sent = mark.value;
        check(sent > 60 && sent < 640, "it is on its way after 70 ms: " + sent);
        mark.to = 40;
        yield 500;
        check(mark.value === 40 && !mark.moving && mark.speed === 0, "turned back, it rests in its place: " + mark.value);
        // A curve that starts again would be a third of the way back by now.
        const after = trail[trail.indexOf(sent) + 1];
        check(after > sent - 60, "it kept its speed for a moment as it was turned back: " + sent + ", then " + after);
        const jumps = trail.slice(1).map((value, i) => Math.abs(value - trail[i]));
        check(jumps.length > 10, "it moved frame by frame: " + jumps.length);

        mark.live = false;
        mark.to = 300;
        check(mark.value === 300 && !mark.moving, "one that isn't live is simply there");
        mark.live = true;
        mark.release(500, -2000);
        yield 30;
        check(mark.value < 500, "let go with a speed, it goes on with it: " + mark.value);
        yield 60;
        mark.halt();
        const held = mark.value;
        yield 60;
        check(mark.value === held, "taken hold of, it stays");
        mark.follow();
        yield 500;
        check(mark.value === 300, "and finds its place again");
    }

    // ---- SurfaceMotion --------------------------------------------------
    function* surfaces() {
        motion.rest();
        check(mover.opacity === 0 && mover.y === -10 && grower.scale === 0.9 && !motion.present, "a surface at rest is away");
        motion.open();
        check(motion.present, "it counts as there from the moment it is asked for");
        yield 60;
        look(stage, "surface-halfway");
        yield 400;
        check(mover.opacity === 1 && mover.y === 0 && grower.scale === 1, "it arrives whole: "
            + [mover.opacity, mover.y, grower.scale]);
        look(stage, "surface-there");
        motion.close();
        check(motion.present, "it is still seen while it goes");
        yield 50;
        motion.open();
        yield 400;
        check(mover.opacity === 1 && mover.y === 0 && grower.scale === 1, "asked back halfway, it is whole again: "
            + [mover.opacity, mover.y, grower.scale]);
        // Within one frame, before the render thread has begun any of it.
        motion.close();
        motion.open();
        motion.close();
        check(grower.scale > 0.5, "a movement that never began leaves no zero behind: " + grower.scale);
        yield 400;
        check(mover.opacity === 0 && mover.y === -10 && grower.scale === 0.9 && !motion.present, "it goes whole: "
            + [mover.opacity, mover.y, grower.scale]);
        motion.open();
        yield 40;
        motion.gone = 0;
        motion.close();
        check(motion.gone === 0, "closed before it was in, it is still there while it goes");
        yield 400;
        check(motion.gone === 1, "and goes once");
        motion.open();
        motion.close();
        motion.open();
        check(grower.scale > 0.5, "nor does one coming in: " + grower.scale);
        yield 400;
        check(mover.opacity === 1 && grower.scale === 1, "and it still arrives: " + [mover.opacity, grower.scale]);
        // Nothing is drawn any more, as behind the lock screen.
        window.visible = false;
        motion.close();
        yield 700;
        check(!motion.present && mover.opacity === 0, "a window that isn't drawn lets go of it all the same");
        window.visible = true;
        yield 100;
    }

    // ---- RollingText ----------------------------------------------------
    function* numbers() {
        const wide = time.implicitWidth;
        check(time.rolling === null, "a number is there from the start");
        time.text = "17:00";
        check(time.rolling !== null && time.implicitWidth === wide, "it rolls in the room it has");
        yield 45;
        look(readings, "numbers-45");
        yield 60;
        look(readings, "numbers-105");
        yield 500;
        check(time.rolling === null, "rolled, it is one text again");
        level.text = "10%";
        yield 70;
        look(readings, "numbers-wider");
        level.text = "15%";
        check(level.rolling === null, "changed again before it has rolled, it is simply there");
        yield 40;
        level.text = "20%";
        check(level.rolling === null, "and stays so while it keeps changing");
        yield 400;
        level.text = "9%";
        check(level.rolling !== null && level.turn === -1, "left alone, it rolls again, down for less");
        yield 60;
        look(readings, "numbers-less");
        yield 400;
        check(level.rolling === null && level.text === "9%", "and rests");
        look(readings, "numbers-rest");
        yield 60;
    }

    FloatingWindow {
        id: window
        visible: true
        implicitWidth: 800
        implicitHeight: 600
        color: "#20242c"

        Item {
            id: stage
            anchors.fill: parent

            Common.Spring {
                id: mark
                to: 40
                length: Common.Theme.steady
                onValueChanged: root.trail.push(value)
            }
            Rectangle { x: mark.value; y: 20; width: 40; height: 20; color: "#52b4ff" }

            Common.SurfaceMotion {
                id: motion
                property int gone: 0
                onPresentChanged: if (!present) gone++
                mover: mover
                grower: grower
                travel: -10
                smallest: 0.9
            }
            Rectangle {
                id: readings
                x: 560
                y: 60
                width: 200
                height: 120
                color: "#1e2432"
                Common.RollingText {
                    id: time
                    x: 20
                    y: 16
                    way: 1
                    length: Common.Theme.calm
                    text: "16:59"
                    font.family: Common.Theme.fontNumeric
                    font.pixelSize: 32
                    font.weight: Common.Theme.weightBold
                    font.features: Common.Theme.tabularNumberFeatures
                    color: "#f4f7fc"
                }
                Common.RollingText {
                    id: level
                    x: 20
                    y: 68
                    width: 120
                    horizontalAlignment: Text.AlignRight
                    text: "9%"
                    font.family: Common.Theme.fontMenu
                    font.pixelSize: 32
                    font.features: Common.Theme.tabularNumberFeatures
                    color: "#f4f7fc"
                }
            }

            Item {
                id: mover
                Item {
                    id: grower
                    x: 400
                    y: 300
                    Rectangle { x: -150; y: -100; width: 300; height: 200; radius: 16; color: "#f4f7fc" }
                }
            }
        }
    }

    property var running: null
    Timer {
        id: next
        interval: 300
        running: true
        onTriggered: {
            if (root.running === null)
                root.running = root.parts();
            let step = { done: true };
            try {
                step = root.running.next();
            } catch (error) {
                root.check(false, String(error));
            }
            if (step.done) {
                console.info("MOTION_RESULT " + (root.failed ? "fail" : "pass"));
                Qt.callLater(Qt.quit);
                return;
            }
            interval = Math.max(1, step.value);
            restart();
        }
    }
}
