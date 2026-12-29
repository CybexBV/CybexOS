// The island's shelf: which files lie on it. No Qt in here, so
// tests/quickshell/shelf-helpers.test.cjs runs it in Node.
//
// An item is { path, added, from }: `from` is "drop" for what someone put
// there and "shot" for a new screenshot. Only the place of a file is kept,
// never a copy.

var MOST = 40;
var MOST_SHOTS = 6;
var SHOT_AGE = 24 * 60 * 60 * 1000;

var IMAGES = /\.(?:png|jpe?g|webp|gif|bmp|avif)$/i;
var KINDS = [
    [/\.(?:mp4|mkv|webm|mov|avi|m4v)$/i, "movie"],
    [/\.(?:mp3|flac|ogg|opus|wav|m4a|aac)$/i, "music_note"],
    [/\.(?:zip|tar|gz|xz|zst|bz2|7z|rar|iso)$/i, "archive"],
    [/\.(?:js|mjs|ts|tsx|jsx|py|rs|go|c|h|cpp|hpp|qml|lua|sh|nix|json|ya?ml|toml|html|css)$/i, "code"]
];

function image(path) {
    return IMAGES.test(path);
}

function glyph(path, folder) {
    if (folder)
        return "folder";
    if (image(path) || /\.svg$/i.test(path))
        return "image";
    var kind = KINDS.find(function (item) { return item[0].test(path); });
    return kind ? kind[1] : "description";
}

// Only a deliberate selection can be bundled. A screenshot arriving while
// the shelf is open must never change which files go in a ZIP.
function actions(paths, folders) {
    if (!paths.length)
        return [];
    var file = paths[0];
    if (paths.length > 1 || folders[file])
        return ["zip"];
    var kind = glyph(file, false);
    if (image(file)) {
        var format = file.split(".").pop().toLowerCase().replace(/^jpeg$/, "jpg");
        var options = ["smaller"];
        if (["jpg", "png", "webp"].includes(format))
            options.push("strip");
        return options.concat(["jpg", "png", "webp"].filter(function (target) {
            return target !== format;
        }), ["zip"]);
    }
    if (kind === "movie")
        return /\.mp4$/i.test(file) ? ["smaller", "mp3", "zip"] : ["smaller", "mp3", "mp4", "zip"];
    if (kind === "music_note" && !/\.mp3$/i.test(file))
        return ["mp3", "zip"];
    return ["zip"];
}

function name(path) {
    return String(path).replace(/\/+$/, "").split("/").pop() || "/";
}

function uri(path) {
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/");
}

// What other programs read when files are dropped on them.
function uriList(paths) {
    return paths.map(function (path) { return uri(path) + "\r\n"; }).join("");
}

// Whether what hangs over the island can be files. A program may pass a key
// instead of the addresses until it is let go, so only pages are certain.
function maybeFiles(urls) {
    for (var i = 0; i < urls.length; i++) {
        if (/^file:/i.test(String(urls[i])) || !/^[a-z][a-z0-9+.-]*:/i.test(String(urls[i])))
            return true;
    }
    return false;
}

// The addresses in the answer of the desktop portal, as busctl prints it.
function fetched(text) {
    try {
        return JSON.parse(text).data[0].filter(function (path) { return typeof path === "string" && path[0] === "/"; })
            .map(uri);
    } catch (error) {
        return [];
    }
}

// The local files among dropped addresses. Pages and files on another machine
// are not something that can lie here.
function paths(urls) {
    var found = [];
    for (var i = 0; i < Math.min(urls.length, 200); i++) {
        var match = /^file:\/\/(?:localhost)?(\/[^?#]*)$/i.exec(String(urls[i]).trim());
        if (!match)
            continue;
        var path;
        try {
            path = decodeURIComponent(match[1]);
        } catch (error) {
            continue;
        }
        if (path.length > 1)
            path = path.replace(/\/+$/, "");
        if (path !== "" && path.indexOf("\0") === -1 && found.indexOf(path) === -1)
            found.push(path);
    }
    return found;
}

// Newest first. What is put there again comes to the front; a screenshot that
// someone puts there themselves stays like any other file.
function add(items, added, from, now) {
    var fresh = added.map(function (path) {
        var old = items.find(function (item) { return item.path === path; });
        return { path: path, added: now, from: old && old.from === "drop" ? "drop" : from };
    });
    return tidy(fresh.concat(items.filter(function (item) { return added.indexOf(item.path) === -1; })), now);
}

function tidy(items, now) {
    var shots = 0;
    return items.filter(function (item) {
        return item.from !== "shot" || (now - item.added < SHOT_AGE && ++shots <= MOST_SHOTS);
    }).slice(0, MOST);
}

function parse(text, now) {
    var data;
    try {
        data = JSON.parse(text);
    } catch (error) {
        return [];
    }
    if (!data || !data.items || typeof data.items.filter !== "function")
        return [];
    return tidy(data.items.filter(function (item) {
        return item && typeof item.path === "string" && item.path[0] === "/" && typeof item.added === "number"
            && (item.from === "drop" || item.from === "shot");
    }).map(function (item) { return { path: item.path, added: item.added, from: item.from }; }), now);
}

function serialize(items) {
    return JSON.stringify({ version: 1, items: items }, null, 2) + "\n";
}

// The answer of the look at the disk, one "number f" or "number d" a line.
function present(text) {
    var found = {};
    String(text).split("\n").forEach(function (line) {
        var match = /^(\d+) ([fd])$/.exec(line);
        if (match)
            found[match[1]] = match[2];
    });
    return found;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { MOST: MOST, MOST_SHOTS: MOST_SHOTS, SHOT_AGE: SHOT_AGE, image: image, glyph: glyph, name: name,
        uri: uri, uriList: uriList, maybeFiles: maybeFiles, fetched: fetched, paths: paths, add: add, tidy: tidy, parse: parse, serialize: serialize,
        present: present, actions: actions };
