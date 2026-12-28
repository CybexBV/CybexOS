// Changing the password (Dialogs/PasswordPage.qml): what goes to the worker
// that does it, and what it answers in plain words. The worker is
// lifecycle/cybexos/password.py; password-change.test.cjs reads its messages
// there, so none can be added without words for it here. No Qt APIs.

var SHORTEST = 8;

// Both passwords go to the worker's stdin and nowhere else. Polkit's policy
// names the system profile's real file, so the link is followed first.
function command(base) {
    var arch = base === "arch";
    return ["sh", "-c", "exec \"$1\" \"$(realpath \"$2\")\"", "sh",
        arch ? "/usr/bin/pkexec" : "/run/wrappers/bin/pkexec",
        arch ? "/usr/bin/cybexos-password-worker" : "/run/current-system/sw/bin/cybexos-password-worker"];
}

// Plain ASCII, whatever the password holds: the worker reads it in whatever
// character set the session has.
function request(current, next) {
    return JSON.stringify({ current: current, "new": next }).replace(/[\u007f-\uffff]/g, function(unit) {
        return "\\u" + ("000" + unit.charCodeAt(0).toString(16)).slice(-4);
    });
}

// Characters, as the worker counts them: a letter outside the common ones is
// two units in a string here.
function long(password) {
    return Array.from(String(password || "")).length >= SHORTEST;
}

var DONE = {
    "Your password is already set to this value.": "That is the password you have already.",
    "Your login and disk password have been changed.": "Your password is changed, for signing in and for the disk.",
    "Your login password has been changed.": "Your password is changed."
};

var FAILED = {
    // What was typed.
    "Use at least 8 characters": "8 letters or more",
    "The password contains unsupported characters": "That password has a character that can't be used.",
    "The password contains unsupported characters or is too long": "That password is too long, or has a character that can't be used.",
    "Enter your current password": "Type the password you have now as well.",
    "The current login password is incorrect. No password was changed": "The first one isn't the password you have now. Nothing was changed.",
    "The current password did not unlock the disk. No password was changed": "You sign in with that password, but it doesn't open the disk. Nothing was changed.",
    // This computer.
    "The account password could not be verified": "Your password couldn't be checked. Nothing was changed.",
    "The password operation could not be completed": "Something on this computer didn't work. Nothing was changed.",
    "This account has no Cybex OS installation password record. No password was changed": "The Cybex OS installer didn't make this account, so its password can't be changed here. Nothing was changed.",
    "The installed root disk is not a single supported LUKS device. No password was changed": "This computer's disk isn't set up the way the installer does it. Nothing was changed.",
    "The disk has no free password slot. No password was changed": "The disk has no room for another password. Nothing was changed.",
    "Password changes require authorization from an installed desktop session": "This only works from your own desktop, on an installed Cybex OS.",
    "Select your normal desktop account": "This changes your own account's password. Sign in with that first.",
    "Invalid password change request": "The password service didn't understand this. Nothing was changed.",
    "Another password change is in progress": "Another change is still running. Try again in a moment.",
    // An earlier change that stopped halfway, or this one.
    "An interrupted password change belongs to another account or disk. No password was changed": "Somebody else's change on this computer isn't finished yet. Nothing was changed.",
    "The interrupted disk password change needs manual recovery. No password was changed": "An earlier change stopped halfway and has to be repaired by hand first. Nothing was changed.",
    "The account password could not be rechecked. Verify your login password, then retry to finish password-change recovery": "It isn't certain which password you have now. See which one unlocks the screen, then change it again with that one.",
    "The login password is unchanged and still unlocks the disk. Retry this password change to finish cleaning up its additional disk key": "You still have the old password. The disk opens with both for now; change it again to finish.",
    "The password change failed. Your previous password was retained": "It didn't work. You still have the old password.",
    "Your new login password also unlocks the disk, but the previous disk key could not be removed. Retry using your new password to finish cleanup": "You have the new password now, but the disk still opens with the old one too. Do this once more, with the new one in both lines, to finish.",
    "Your new password was set for login and disk unlock, but password integration did not finish. Keep the previous password for any login-keyring recovery": "You have the new password now, for signing in and for the disk. Your saved passwords may still ask for the old one: keep it for that.",
    "Your new password was set for login, but password integration did not finish. Keep the previous password for any login-keyring recovery": "You have the new password now. Your saved passwords may still ask for the old one: keep it for that.",
    "The password change failed. Review your current login and disk passwords before restarting.": "It didn't work, and it isn't certain which password you have now. Lock the screen and see which one opens it before you restart.",
    // An update that has to finish first.
    "A system update is waiting for a restart. Restart your computer first, then change your password so your login and disk encryption stay in sync.": "An update waits for a restart. Restart first, then change your password.",
    "A system update or rollback is in progress. Wait for it to finish before changing your password.": "An update is running. Change your password once that is done.",
    "A pending or unrecovered system update state is present. Restart your computer or recover the pending update before changing your password.": "An update isn't finished. Restart first, then change your password.",
    "The pending system update state could not be read. Restart your computer or recover the pending update before changing your password.": "An update isn't finished. Restart first, then change your password.",
    "The pending system update state is unreadable. Restart your computer or recover the pending update before changing your password.": "An update isn't finished. Restart first, then change your password.",
    "An unrecovered boot journal is present. Recover the system update state before changing your password.": "An update went wrong and has to be repaired first, with sudo cybexos-admin recover.",
    "The system update status could not be read. Complete recovery (`sudo cybexos-admin recover`) before changing your password.": "An update went wrong and has to be repaired first, with sudo cybexos-admin recover.",
    "The system update status is unreadable. Complete recovery (`sudo cybexos-admin recover`) before changing your password.": "An update went wrong and has to be repaired first, with sudo cybexos-admin recover.",
    "System update recovery has not been verified yet. Complete recovery (`sudo cybexos-admin recover`) before changing your password.": "An update went wrong and has to be repaired first, with sudo cybexos-admin recover."
};

var REFUSED = "It wasn't allowed, so nothing was changed.";
var STOPPED = "The password service stopped without an answer. Lock the screen and see which password opens it before you restart.";
var UNKNOWN = "It didn't work.";

// { done, text, reason }: `reason` is the worker's own sentence where there
// are no plain words for it. Without an answer, pkexec's own status says
// whether the worker ever ran: 126 when it was turned down, 127 when it could
// not be allowed or started.
function outcome(body, code) {
    var answer = null;
    try {
        answer = JSON.parse(String(body || ""));
    } catch (error) {
        answer = null;
    }
    if (!answer || typeof answer !== "object")
        return { done: false, text: code === 126 || code === 127 ? REFUSED : STOPPED, reason: "" };
    var said = String((answer.success === true ? answer.message : answer.error) || "");
    var words = answer.success === true ? DONE : FAILED;
    if (Object.prototype.hasOwnProperty.call(words, said))
        return { done: answer.success === true, text: words[said], reason: "" };
    return { done: answer.success === true, text: answer.success === true ? DONE["Your login password has been changed."] : UNKNOWN, reason: said };
}

// Everything it can say, for the translations.
function texts() {
    return [DONE, FAILED].reduce(function(all, words) {
        return all.concat(Object.keys(words).map(function(key) { return words[key]; }));
    }, [REFUSED, STOPPED, UNKNOWN]);
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { SHORTEST: SHORTEST, DONE: DONE, FAILED: FAILED, command: command, request: request, long: long,
        outcome: outcome, texts: texts };
