pragma Singleton

import QtQuick
import Quickshell
import "I18nHelpers.js" as I18nHelpers
import "LocaleNames.js" as LocaleNames

// The shell's own text in the session's language. Settings → Region sets
// the system language, which applies at the next login to every
// application; the shell follows the same rule rather than offering a
// language choice of its own. CYBEXOS_LANG overrides it for tests and
// screenshots. Untranslated text stays English.
Singleton {
    id: root

    readonly property string language: I18nHelpers.languageFor([
        Quickshell.env("CYBEXOS_LANG"), Quickshell.env("LC_ALL"),
        Quickshell.env("LC_MESSAGES"), Quickshell.env("LANG")])

    // Load non-English catalogs by URL only when active so English sessions
    // never parse unused translation tables during login startup.
    Loader {
        id: catalogLoader
        active: root.language === "nl"
        asynchronous: false
        source: active ? Qt.resolvedUrl("i18n/NlCatalog.qml") : ""
    }
    readonly property var loadedCatalog: catalogLoader.item
    readonly property var catalog: loadedCatalog ? loadedCatalog.messages : ({})

    function tr(text: string): string {
        return I18nHelpers.translate(root.catalog, text);
    }

    // tr() with positional %1…%9 arguments filled in after translation.
    function format(text: string, args: var): string {
        return I18nHelpers.format(root.catalog, text, args);
    }

    // A shortcut's label. Numbered labels are composed in bindings.lua
    // ("Switch to workspace 3"), so they translate through "<stem> %1".
    function actionLabel(label: string): string {
        const numbered = /^(.*\D)\s+(\d+)$/.exec(label);
        if (numbered && I18nHelpers.translate(root.catalog, numbered[1] + " %1") !== numbered[1] + " %1")
            return root.format(numbered[1] + " %1", [numbered[2]]);
        return root.tr(label);
    }

    // Dates in the session's language. Qt.formatDateTime and Qt.formatDate
    // always write English day and month names ("Wednesday 2 December" in a
    // Dutch session); this writes them in the shell's language ("woensdag
    // 2 december"). Formats are Qt's ("dddd d MMMM"). Times without names
    // keep Qt.formatTime.
    readonly property var dateLocale: Qt.locale(language === "nl" ? "nl_NL" : "en_US")

    function formatDate(value: var, format: string): string {
        const date = value instanceof Date ? value : new Date(value);
        return isNaN(date.getTime()) ? "" : date.toLocaleString(root.dateLocale, format);
    }

    // A POSIX locale value by name in the session's language: "en_US.UTF-8"
    // is "English (United States)", "Engels (Verenigde Staten)" in Dutch.
    // An unknown language keeps the raw value.
    function localeName(value: string): string {
        const found = LocaleNames.names(value);
        if (!found)
            return value;
        return found.territory ? root.format("%1 (%2)", [root.tr(found.language), root.tr(found.territory)])
            : root.tr(found.language);
    }
}
