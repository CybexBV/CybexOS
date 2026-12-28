import QtQuick
import QtTest

// A window over the desktop that did not get the keyboard lets go for a moment
// and asks again; one that has it, or is gone, is left alone.
Item {
    readonly property Item claim: loader.item

    // By its address: its folder also holds types qmltestrunner can't load.
    Loader { id: loader; source: "../../desktop/quickshell/Common/KeyboardClaim.qml" }
    SignalSpy { id: let_go; target: claim; signalName: "lettingGoChanged" }

    TestCase {
        name: "KeyboardClaim"

        function init() {
            claim.wanted = false;
            claim.held = false;
            let_go.clear();
        }

        function test_asks_again_until_it_has_it() {
            claim.wanted = true;
            tryCompare(claim, "lettingGo", true, 1000);
            tryCompare(claim, "lettingGo", false, 1000);
            tryCompare(claim, "asked", 2, 1000);
            claim.held = true;
            tryCompare(claim, "lettingGo", false, 1000);
            let_go.clear();
            wait(600);
            compare(let_go.count, 0);
        }

        function test_leaves_a_window_alone_that_has_it_or_is_gone() {
            claim.held = true;
            claim.wanted = true;
            wait(600);
            compare(let_go.count, 0);
            claim.wanted = false;
            claim.held = false;
            wait(600);
            compare(let_go.count, 0);
        }

        function test_starts_afresh_for_the_next_window() {
            claim.wanted = true;
            tryVerify(() => claim.lettingGo, 1000);
            claim.wanted = false;
            compare(claim.lettingGo, false);
            compare(claim.asked, 0);
        }
    }
}
