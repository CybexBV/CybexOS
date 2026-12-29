pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../../Common"

Grid {
    id: commands
    width: parent ? parent.width : 0
    columns: width < Theme.px(340) ? 1 : 2
    spacing: Theme.px(6)

    component Tool: PanelRow {
        width: Math.floor((commands.width - commands.spacing * (commands.columns - 1)) / commands.columns)
        x: 0
    }

    Tool {
        glyph: "search"
        label: I18n.tr("Search")
        onPressed: Launcher.show(Screens.byName(Popouts.hostScreenName))
    }
    Tool {
        glyph: "overview"
        label: I18n.tr("Window overview")
        onPressed: Overview.show(Screens.byName(Popouts.hostScreenName))
    }
    Tool {
        glyph: "assistant"
        label: I18n.tr("Ask Cybex")
        onPressed: Assistant.show(Popouts.hostScreenName)
    }
    Tool {
        glyph: "sticky_note_2"
        label: I18n.tr("Notes")
        onPressed: Popouts.openPanel("notes")
    }
    Tool {
        glyph: "alarm"
        label: I18n.tr("Reminders")
        onPressed: Popouts.openPanel("reminders")
    }
    Tool {
        glyph: "partly_cloudy_night"
        label: I18n.tr("Weather")
        onPressed: Popouts.openPanel("weather")
    }
    Tool {
        glyph: "document_scanner"
        label: I18n.tr("Copy text")
        onPressed: Popouts.capture(["screen-ocr"])
    }
    Tool {
        glyph: "photo_camera"
        label: I18n.tr("Screenshot")
        onPressed: Popouts.capture(["screenshot", "region"])
    }
    Tool {
        glyph: "deployed_code_update"
        label: I18n.tr("Software Update")
        onPressed: {
            Popouts.close();
            Updates.show();
        }
    }
    Tool {
        glyph: "sports_esports"
        label: I18n.tr("Game mode")
        selected: GameMode.active
        onPressed: Quickshell.execDetached([GameMode.helper, "toggle"])
    }
    Tool {
        glyph: "sunset"
        label: I18n.tr("Night light")
        selected: SysInfo.nightLightEffective
        onPressed: SysInfo.toggleNightLight()
    }
    Tool {
        visible: Dictation.available
        glyph: "mic"
        label: I18n.tr("Dictate")
        onPressed: {
            Popouts.close();
            Dictation.toggle();
        }
    }
}
