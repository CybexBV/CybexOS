const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

// The island's shelf: which files lie on it.
const S = load("ShelfHelpers.js");
const plain = value => JSON.parse(JSON.stringify(value));

test("only local files can lie on it, by their real names", () => {
    assert.deepEqual(plain(S.paths(["file:///home/me/a%20b.png", "file://localhost/tmp/x", "file:///tmp/map/", "file:///tmp/x",
        "https://example.org/a.png", "file://server/share/a", "file:///bad%ZZ", "file:///a%00b", "/tmp/plain"])),
        ["/home/me/a b.png", "/tmp/x", "/tmp/map"]);
    for (const path of ["/tmp/ä ß#?%.txt", "/a'b\"c", "/x\ny"])
        assert.deepEqual(plain(S.paths([S.uri(path)])), [path], "there and back");
    assert.equal(S.uriList(["/a b", "/c"]), "file:///a%20b\r\nfile:///c\r\n");
});

test("a web page over the island doesn't open the shelf, a file does", () => {
    assert.ok(S.maybeFiles(["file:///tmp/a"]));
    assert.ok(S.maybeFiles(["1a2b3c4d"]), "the portal's key, before it is let go");
    assert.ok(!S.maybeFiles(["https://example.org"]));
    assert.ok(!S.maybeFiles([]));
    assert.deepEqual(plain(S.fetched('{"type":"as","data":[["/tmp/a b","relative"]]}')), ["file:///tmp/a%20b"]);
    assert.deepEqual(plain(S.fetched("Call failed")), []);
});

test("newest first, each file once, and what someone put there stays theirs", () => {
    let items = S.add([], ["/a", "/b"], "drop", 1);
    items = S.add(items, ["/shot.png"], "shot", 2);
    items = S.add(items, ["/b"], "shot", 3);
    assert.deepEqual(plain(items.map(item => [item.path, item.from])), [["/b", "drop"], ["/shot.png", "shot"], ["/a", "drop"]]);
    assert.equal(S.add(items, ["/shot.png"], "drop", 4)[0].from, "drop");
});

test("screenshots leave by themselves; dropped files don't", () => {
    const shots = Array.from({ length: 9 }, (_, n) => ({ path: "/s" + n, added: 1000 - n, from: "shot" }));
    assert.equal(S.tidy(shots, 1000).length, S.MOST_SHOTS);
    assert.deepEqual(plain(S.tidy([{ path: "/s", added: 0, from: "shot" }, { path: "/d", added: 0, from: "drop" }], S.SHOT_AGE).map(item => item.path)), ["/d"]);
    assert.equal(S.add([], Array.from({ length: 60 }, (_, n) => "/f" + n), "drop", 1).length, S.MOST);
});

test("the kept list survives a restart, and nonsense in it doesn't matter", () => {
    const items = S.add([], ["/a", "/b"], "drop", 5);
    assert.deepEqual(plain(S.parse(S.serialize(items), 6)), plain(items));
    for (const text of ["", "{", "[]", "null", '{"items":3}'])
        assert.deepEqual(plain(S.parse(text, 1)), [], text);
    assert.deepEqual(plain(S.parse('{"items":[{"path":"a","added":1,"from":"drop"},{"path":"/a","added":"1","from":"drop"},{"path":"/a","added":1,"from":"x"},null]}', 1)), []);
});

test("each kind has its own sign, and the look at the disk is read line by line", () => {
    assert.deepEqual(["/a.PNG", "/a.svg", "/a.mp4", "/a.flac", "/a.tar.gz", "/a.qml", "/a.pdf", "/a"].map(path => S.glyph(path, false)),
        ["image", "image", "movie", "music_note", "archive", "code", "description", "description"]);
    assert.equal(S.glyph("/a.png", true), "folder");
    assert.equal(S.name("/tmp/a/"), "a");
    assert.deepEqual(plain(S.present("0 f\n2 d\nx\n")), { 0: "f", 2: "d" });
});

test("the shelf offers actions for the selection, with no conversion back to the same format", () => {
    const actions = (...paths) => plain(S.actions(paths, { "/folder.png": true }));
    assert.deepEqual(actions(), []);
    assert.deepEqual(actions("/photo.JPEG"), ["smaller", "strip", "png", "webp", "zip"]);
    assert.deepEqual(actions("/photo.webp"), ["smaller", "strip", "jpg", "png", "zip"]);
    assert.deepEqual(actions("/photo.PNG"), ["smaller", "strip", "jpg", "webp", "zip"]);
    assert.deepEqual(actions("/scan.bmp"), ["smaller", "jpg", "png", "webp", "zip"]);
    assert.deepEqual(actions("/film.MOV"), ["smaller", "mp3", "mp4", "zip"]);
    assert.deepEqual(actions("/film.mp4"), ["smaller", "mp3", "zip"]);
    assert.deepEqual(actions("/song.flac"), ["mp3", "zip"]);
    for (const path of ["/folder.png", "/box", "/song.mp3", "/manual.pdf"])
        assert.deepEqual(actions(path), ["zip"]);
    assert.deepEqual(actions("/one.jpg", "/two.jpg"), ["zip"]);
});
