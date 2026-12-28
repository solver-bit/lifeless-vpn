import QtQuick
import Quickshell

// Каталог приложений для медальонов.
//
// Страница 0 — приложения из настроек (satellites.applications). Если включён
// pageAllApps, остальные установленные .desktop-файлы добавляются следующими
// страницами по 7 штук. Клик по планете листает страницы.
QtObject {
    id: catalog

    property var ids: []
    property var pageIds: []
    property bool includeAllApps: true
    property int pageSize: 7

    // Индекс в массиве соответствует позиции медальона на орбите,
    // даже если какой-то .desktop ещё не найден (тогда там null).
    property var pages: []
    property var entries: []
    property int page: 0

    property int retries: 0
    property int maxRetries: 60

    function desktopValues() {
        var model = DesktopEntries.applications;
        if (!model || !model.values)
            return [];
        return model.values;
    }

    function buildPages() {
        var favorites = [];
        var missing = 0;

        // На старте модель .desktop-файлов ещё пуста, а byId до её загрузки
        // возвращает null. heuristicLookup в этот момент подставляет случайные
        // приложения, поэтому используем только точный byId и ждём загрузку.
        for (var i = 0; i < ids.length; i++) {
            var entry = DesktopEntries.byId(ids[i]);
            if (!entry)
                missing++;
            favorites.push(entry ? entry : null);
        }

        var out = [favorites];
        var values = desktopValues();

        // Если в настройках заданы свои страницы (satellites.pages), они важнее
        // автоматического списка установленных приложений.
        if (pageIds && pageIds.length > 0) {
            for (var pi = 0; pi < pageIds.length; pi++) {
                var pageList = pageIds[pi] || [];
                var pageEntries = [];
                for (var pj = 0; pj < pageList.length && pj < pageSize; pj++) {
                    var pageEntry = DesktopEntries.byId(String(pageList[pj]));
                    if (!pageEntry)
                        missing++;
                    pageEntries.push(pageEntry ? pageEntry : null);
                }
                out.push(pageEntries);
            }
        } else if (includeAllApps && pageSize > 0) {
            if (values.length === 0)
                missing++;

            var used = ({});
            for (var f = 0; f < favorites.length; f++) {
                if (favorites[f])
                    used[favorites[f].id] = true;
            }

            var others = [];
            for (var j = 0; j < values.length; j++) {
                var app = values[j];
                if (!app || !app.id || !app.name)
                    continue;
                if (app.noDisplay)
                    continue;
                if (used[app.id])
                    continue;
                used[app.id] = true;
                others.push(app);
            }

            others.sort(function(a, b) {
                return String(a.name).localeCompare(String(b.name));
            });

            for (var k = 0; k < others.length; k += pageSize)
                out.push(others.slice(k, k + pageSize));
        }

        pages = out;
        if (page >= pages.length)
            page = 0;
        entries = pages.length > 0 ? pages[page] : [];

        if (missing > 0 && retries < maxRetries) {
            retries++;
            retryTimer.interval = Math.min(1200, 120 + retries * 80);
            retryTimer.restart();
        } else if (missing > 0) {
            console.warn("ORBITAL: не найдены .desktop-файлы:", ids.join(", "));
        }
    }

    function setPage(index) {
        if (pages.length === 0)
            return;
        var next = ((index % pages.length) + pages.length) % pages.length;
        page = next;
        entries = pages[next];
    }

    function nextPage() {
        setPage(page + 1);
    }

    // Страницу не сбрасываем при каждом перечитывании настроек: Serpantinum
    // перезаписывает settings.json и без правок ORBITAL. buildPages() сам
    // сдвинет page, если страниц стало меньше.
    onIdsChanged: {
        retries = 0;
        buildPages();
    }

    onPageIdsChanged: {
        retries = 0;
        buildPages();
    }

    onIncludeAllAppsChanged: {
        retries = 0;
        buildPages();
    }

    onPageSizeChanged: {
        retries = 0;
        buildPages();
    }

    property Connections desktopConnections: Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            catalog.retries = 0;
            catalog.buildPages();
        }
    }

    property Timer retryTimer: Timer {
        interval: 200
        repeat: false
        onTriggered: catalog.buildPages()
    }

    Component.onCompleted: buildPages()
}
