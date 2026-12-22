// The movement of Spring.qml: a mark on a spring that is damped just enough
// never to swing past its place by itself. Kept free of Qt APIs so
// tests/quickshell/spring.test.cjs can run it under Node.

// How stiff a spring is that arrives, to within a hundredth of its way, in
// `length` milliseconds.
function stiffness(length) {
    return 6638 / Math.max(1, length);
}

// Where the mark is `seconds` later. `gap` is how far it still is from its
// place and `speed` how fast it moves, both signed the same way. This is the
// spring's own formula and no approximation, so frames may come at any pace
// and a late one changes nothing.
function step(gap, speed, length, seconds) {
    var pull = stiffness(length);
    var carried = speed + pull * gap;
    var left = Math.exp(-pull * Math.max(0, seconds));
    var reached = gap + carried * Math.max(0, seconds);
    return { gap: reached * left, speed: (carried - pull * reached) * left };
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { stiffness: stiffness, step: step };
