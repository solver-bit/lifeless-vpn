import QtQuick

QtObject {
    id: launcher

    function launch(entry) {
        if (!entry)
            return false;
        try {
            entry.execute();
            return true;
        } catch (e) {
            console.warn("ORBITAL: не удалось запустить", entry ? entry.name : "?", e);
            return false;
        }
    }
}
