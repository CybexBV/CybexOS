const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

test("network details poll only while acquired and serialize snapshots", () => {
    const controller = read("Common/NetworkDetails.qml");
    assert.match(controller, /function acquire\(\)/);
    assert.match(controller, /function release\(\)/);
    assert.match(controller, /readonly property int pollIntervalMs:\s*1500/);
    assert.match(controller, /interval:\s*root\.pollIntervalMs/);
    assert.match(controller, /running:\s*root\.acquired/);
    assert.match(controller, /if \(snapshotProc\.running\)[\s\S]*snapshotAgain = true/);
    assert.match(controller, /scannerDevice\.scannerEnabled = false/);
    assert.match(controller, /NetworkHelpers\.calculateRates/);
    assert.match(controller, /NetworkHelpers\.updatePingHistory/);
});

test("the live network figures start no process per sample", () => {
    const controller = read("Common/NetworkDetails.qml");
    // Throughput: the 1.5 s tick reads sysfs counters through FileView.
    assert.match(controller,
        /id: detailsPoll\s*interval: root\.pollIntervalMs\s*repeat: true\s*running: root\.acquired\s*onTriggered: \{\s*root\.sampleCounters\(\);\s*root\.checkPinger\(internetPinger\);/);
    for (const counter of ["rx_bytes", "tx_bytes"])
        assert.match(controller, new RegExp(
            `FileView \\{[^}]*counterPath\\(root\\.counterInterface, "${counter}"\\)[^}]*blockAllReads: true`));
    assert.match(controller, /readonly property string counterInterface: acquired \? primaryInterface : ""/);
    // Latency: one long-lived pinger, stopped when released.
    assert.match(controller, /readonly property string internetPingTarget: acquired && snapshotPrimary/);
    assert.match(controller, /onInternetPingTargetChanged: restartPinger\(internetPinger, internetPingTarget\)/);
    assert.match(controller, /id: pingRetry[\s\S]{0,80}running: root\.acquired\s*&&/);
    // The snapshot follows NetworkManager's single monitor plus a slow poll.
    assert.match(controller,
        /id: snapshotPoll\s*interval: root\.snapshotIntervalMs\s*repeat: true\s*running: root\.acquired\s*onTriggered: root\.refresh\(\)/);
    assert.match(controller, /readonly property int snapshotIntervalMs:\s*10000/);
    assert.match(controller,
        /target: NetworkStatus\s*function onMonitorEvent\(line\) \{\s*if \(root\.acquired\)\s*snapshotDebounce\.restart\(\);/);
    assert.match(controller, /function onMonitorRunningChanged\(\) \{\s*if \(root\.acquired\)/);
    assert.doesNotMatch(controller, /result\.diagnostics/,
        "ping results no longer come from the snapshot helper");
    const release = controller.slice(controller.indexOf("function release()"),
        controller.indexOf("function syncScanner()"));
    for (const timer of ["detailsPoll", "snapshotPoll", "snapshotDebounce"])
        assert.match(release, new RegExp(`${timer}\\.stop\\(\\)`));
});

test("sysfs counter samples feed the existing rate math and the primary device", () => {
    const D = load("NetworkDetailsHelpers.js");
    const N = load("NetworkHelpers.js");
    assert.equal(D.counterPath("wlan0", "rx_bytes"), "/sys/class/net/wlan0/statistics/rx_bytes");
    assert.equal(D.counterPath("enp0s31f6", "tx_bytes"), "/sys/class/net/enp0s31f6/statistics/tx_bytes");
    for (const bad of ["", "..", "../../etc", "wlan0/../x", "a b"])
        assert.equal(D.counterPath(bad, "rx_bytes"), "", bad);
    assert.equal(D.counterPath("wlan0", "rx_errors"), "");

    const first = D.counterSample("wlan0", "1000\n", "500\n", 1000);
    assert.deepEqual(first, { interface: "wlan0", rxBytes: 1000, txBytes: 500, timestamp: 1000 });
    const second = D.counterSample("wlan0", "4000\n", "1500\n", 2500);
    const rate = N.calculateRates(N.calculateRates(null, first, 1000).next, second, 2500);
    assert.equal(rate.download, 2000);
    assert.equal(rate.upload, 1000 / 1.5);
    assert.deepEqual(D.counterSample("wlan0", "", "junk", 3000),
        { interface: "wlan0", rxBytes: null, txBytes: null, timestamp: 3000 });

    const device = { interface: "wlan0", ipv4: "192.168.1.20", rxBytes: 10, txBytes: 20 };
    const merged = D.withCounters(device, "wlan0", second);
    assert.deepEqual(merged, { interface: "wlan0", ipv4: "192.168.1.20", rxBytes: 4000, txBytes: 1500 });
    assert.equal(device.rxBytes, 10, "the snapshot object is not mutated");
    assert.equal(D.withCounters(device, "eth0", second), device);
    assert.equal(D.withCounters(device, "wlan0", null), device);
    assert.equal(D.withCounters(null, "wlan0", second), null);
});

test("long-lived ping output becomes one latency or loss sample per probe", () => {
    const D = load("NetworkDetailsHelpers.js");
    assert.equal(D.parsePingLine("PING 1.1.1.1 (1.1.1.1) 56(84) bytes of data."), null);
    assert.deepEqual(D.parsePingLine("64 bytes from 1.1.1.1: icmp_seq=3 ttl=57 time=14.2 ms"),
        { seq: 3, ms: 14.2 });
    assert.deepEqual(D.parsePingLine("64 bytes from 10.0.0.1: icmp_seq=4 ttl=64 time<1 ms"),
        { seq: 4, ms: 1 });
    assert.deepEqual(D.parsePingLine("no answer yet for icmp_seq=5"), { seq: 5, ms: null });
    assert.equal(D.parsePingLine("ping: sendmsg: Network is unreachable"), null);

    // A reply that arrives after its probe was counted lost, and a DUP!,
    // add nothing; the sequence wraps at 16 bits.
    assert.deepEqual(D.pingSample(-1, "no answer yet for icmp_seq=1"), { seq: 1, ms: null });
    assert.equal(D.pingSample(1, "64 bytes from 1.1.1.1: icmp_seq=1 ttl=57 time=1600 ms"), null);
    assert.equal(D.pingSample(2, "64 bytes from 1.1.1.1: icmp_seq=2 ttl=57 time=9 ms (DUP!)"), null);
    assert.deepEqual(D.pingSample(65535, "64 bytes from 1.1.1.1: icmp_seq=0 ttl=57 time=9 ms"),
        { seq: 0, ms: 9 });

    // A pinger that cannot send prints no per-probe line at all.
    assert.equal(D.missedProbes(0, 1500, 1500), 0);
    assert.equal(D.missedProbes(0, 2999, 1500), 0);
    assert.equal(D.missedProbes(0, 3000, 1500), 1);
    assert.equal(D.missedProbes(0, 7600, 1500), 4);
    assert.equal(D.missedProbes(0, 5000, 0), 0);

    assert.deepEqual(D.pingCommand("192.168.1.1", 1500),
        ["env", "LC_ALL=C", "ping", "-n", "-O", "-i", "1.5", "--", "192.168.1.1"]);
    assert.deepEqual(D.pingCommand("fe80::1", 1500).slice(-2), ["--", "fe80::1"]);
    for (const bad of ["", "-f", "example.com", "1.1.1.1 -c 1", "fe80::1%wlan0", null]) {
        assert.equal(D.pingCommand(bad, 1500), null, bad);
        assert.equal(D.pingTarget(bad), "", bad);
    }
    assert.equal(D.pingTarget("192.168.1.1"), "192.168.1.1");
});

test("the pinger command and parser agree with the installed ping",
    { skip: spawnSync("ping", ["-V"]).status !== 0 && "ping is not installed" }, t => {
    const D = load("NetworkDetailsHelpers.js");
    const argv = D.pingCommand("127.0.0.1", 200);
    const run = spawnSync("timeout", ["0.7", ...argv], { encoding: "utf8" });
    if (!/icmp_seq=/.test(run.stdout)) {
        // A restricted container may deny ICMP sockets; anything else is a failure.
        assert.match(run.stderr, /permi|not permitted|socket/i, run.stdout + run.stderr);
        t.skip("ICMP sockets are not permitted here");
        return;
    }
    let lastSeq = -1;
    const samples = [];
    for (const line of run.stdout.split("\n")) {
        const sample = D.pingSample(lastSeq, line);
        if (sample) {
            lastSeq = sample.seq;
            samples.push(sample);
        }
    }
    assert.ok(samples.length >= 2, run.stdout);
    assert.ok(samples.every(sample => sample.ms !== null && sample.ms >= 0), run.stdout);
});

test("DNS choices remain profile-backed and Wi-Fi band options stay out of the view", () => {
    const panel = read("Popovers/Drawer/DrawerNetwork.qml");
    const controller = read("Common/NetworkDetails.qml");
    for (const provider of ["Automatic", "Cloudflare", "Google"])
        assert.ok(panel.includes(`value: "${provider}"`), provider);
    assert.match(panel, /NetworkDetails\.setDns\(provider, \[\]\)/);
    assert.match(panel, /opacity:\s*NetworkDetails\.dnsBusy \? 0\.5 : 1/);
    assert.doesNotMatch(panel, /WI-FI BAND|NetworkDetails\.(?:bandAvailable|setBand)/);
    assert.match(controller, /command:\s*\["python3", root\.helper, "dns"\]/);
});

test("Wi-Fi passwords are typed masked and dropped once sent or abandoned", () => {
    const panel = read("Popovers/Drawer/DrawerNetwork.qml");
    assert.match(panel, /echoMode:\s*TextInput\.Password/);
    assert.match(panel, /onAccepted:\s*root\.submitPassword\(text\)/);
    assert.match(panel, /function foldCredentials\(\) \{\s*credentialSsid = "";\s*credentialPassword = "";/);
    assert.match(panel, /if \(accepted\) \{\s*foldCredentials\(\);/);
});

test("one disposable network overlay is registered at shell scope", () => {
    const shell = read("shell.qml");
    const overlay = read("NetworkOverlayWindow.qml");
    const state = read("Common/NetworkOverlayState.qml");
    assert.equal((shell.match(/NetworkOverlayWindow(?:\.qml"|\s*\{)/g) || []).length, 1);
    assert.match(state, /function openQr\(screen, interfaceName\)/);
    assert.match(state, /function openSpeedTest\(screen, interfaceName\)/);
    assert.match(state, /property var speedDevices:\s*\[\]/);
    assert.match(state, /NetworkDetails\.physicalDevices\.filter/);
    assert.match(state, /function selectSpeedInterface\(interfaceName\)/);
    assert.match(state, /function close\(\)/);
    assert.match(state, /Popouts\.close\(\)/);
    assert.match(state, /Launcher\.close\(\)/);
    assert.match(overlay, /open:\s*NetworkOverlayState\.open/);
    // Its page is there from its opening until it has faded away, and then
    // gone with whatever it held.
    assert.match(overlay, /if \(NetworkOverlayState\.open \|\| !present\)\s*page\.source = "";/);
    assert.match(overlay, /onPresentChanged: if \(!present\) load\(\)/);
    assert.match(overlay, /onDismissed:\s*NetworkOverlayState\.close\(\)/);
    const dialog = read("Dialogs/DialogWindow.qml");
    assert.match(dialog, /Keys\.onEscapePressed: if \(!root\.takeBack\(\)\) root\.dismissed\(\)/);
    assert.match(dialog, /onCleared: if \(root\.shown\) root\.dismissed\(\)/, "a click beside it");
    assert.match(dialog, /readonly property bool away: NetworkOverlayState\.authenticationActive/, "it makes way for the password box");
});

test("QR generation is immediate and sustained speed tests support device switching", () => {
    const share = read("Dialogs/WifiShare.qml"), speed = read("Dialogs/SpeedTest.qml");
    assert.match(share, /stdinEnabled:\s*true/);
    assert.match(share, /Component\.onCompleted:[\s\S]{0,600}start\(\)/);
    assert.match(share, /pendingRequest = \{[\s\S]{0,100}uuid: info\.uuid/);
    assert.match(share, /Component\.onDestruction:[\s\S]{0,200}matrix = \[\]/);
    assert.match(speed, /visible: root\.devices\.length > 1/, "a choice only where there is one");
    assert.match(speed, /NetworkOverlayState\.selectSpeedInterface\(interfaceName\);\s*NetworkSpeed\.start\(interfaceName\)/);
    assert.match(speed, /label:\s*NetworkSpeed\.testing\s*\?\s*"Stop"\s*:\s*"Test again"/);
    // A Process that goes with its page is killed on the spot, before the
    // helper has ended its transfers: it stays, and is asked to stop.
    assert.doesNotMatch(speed, /Process \{/);
    assert.match(speed, /Component\.onDestruction: NetworkSpeed\.stop\(\)/);
    const meter = read("Common/NetworkSpeed.qml");
    assert.match(meter, /^pragma Singleton/);
    assert.match(meter, /network-speedtest\.py", "--interface", root\.interfaceName\]/);
    assert.match(meter, /function stop\(\) \{[\s\S]{0,140}speedProc\.signal\(15\)/);

    const speedHelper = read("scripts/network-speedtest.py");
    assert.match(speedHelper, /api\.fast\.com\/netflix\/speedtest\/v2/);
    assert.match(speedHelper, /NETWORK_SPEEDTEST_PARALLEL", 8/);
    assert.match(speedHelper, /NETWORK_SPEEDTEST_PHASE_SECONDS", 5\.0/);
    assert.match(speedHelper, /rx_bytes/);
    assert.match(speedHelper, /tx_bytes/);
    assert.match(speedHelper, /"--interface", interface/);
});

test("the speed test's line, numbers and words come from what was measured", () => {
    const N = load("NetworkHelpers.js");
    assert.deepEqual([0, 0.04, 9.44, 9.96, 47.2, 412.6].map(N.speedText), ["0", "0.0", "9.4", "10", "47", "413"]);
    assert.deepEqual(N.speedLine([], 20, 300, 40), []);
    assert.deepEqual(N.speedLine([0, 0], 20, 300, 40), [], "nothing passed yet");
    const line = N.speedLine([50, 100], 4, 400, 100);
    assert.deepEqual(line.map(point => Math.round(point.x)), [0, 100, 200], "it grows to the right");
    assert.deepEqual(line.map(point => Math.round(point.y)), [100, 57, 14], "the highest sets the height");
    assert.equal(N.speedLine([1, 2, 3], 2, 300, 40).at(-1).x, 300, "more than were promised still fit");
    assert.deepEqual([100, 1000, 2500, 0, undefined].map(N.linkSpeed), ["100 Mbit/s", "1 Gbit/s", "2.5 Gbit/s", "", ""]);
    assert.deepEqual([82, 55, 35, 5, -1, undefined].map(signal => N.signalWords("Studio", signal)),
        ["%1, strong signal", "%1, good signal", "%1, fair signal", "%1, weak signal", "%1", "%1"]);
    assert.deepEqual(N.helperResult("not json"), { success: false, error: "" });
    assert.deepEqual(N.helperResult('{"success":true}'), { success: true });
});
