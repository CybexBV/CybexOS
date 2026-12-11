import QtQml
import Quickshell.Services.UPower

// Loaded lazily by PowerProfileState after the bar's first frame once
// org.freedesktop.UPower.PowerProfiles is live on the system bus.
QtObject {
    readonly property bool hasPerformanceProfile: PowerProfiles.hasPerformanceProfile
    readonly property int profile: PowerProfiles.profile

    function setProfile(value: int): void {
        if (value === PowerProfile.PowerSaver)
            PowerProfiles.profile = PowerProfile.PowerSaver;
        else if (value === PowerProfile.Performance)
            PowerProfiles.profile = PowerProfile.Performance;
        else if (value === PowerProfile.Balanced)
            PowerProfiles.profile = PowerProfile.Balanced;
    }
}
