// Fixed-URL optional wrapper: source-only previews may lack the native module.
import QtQml
import CybexOS.Images 1.0

QtObject {
    readonly property bool ready: IconIndex.ready
    readonly property int revision: IconIndex.revision
    function path(name: string): string {
        return IconIndex.path(name);
    }
    function refresh(): void {
        IconIndex.refresh();
    }
}
