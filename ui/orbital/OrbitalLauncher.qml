import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "Configuration"
import "Scene"
import "Services"

ShellRoot {
    id: root

    readonly property var layout: AppConfig.layout
    readonly property var planetCfg: AppConfig.planet
    readonly property var orbits: AppConfig.orbits
    readonly property var satCfg: AppConfig.satellites
    readonly property var particleCfg: AppConfig.particles
    readonly property var motionCfg: AppConfig.motion

    readonly property real panelWidth: layout.panelWidth || 600
    readonly property real satSize: satCfg.size || 40
    readonly property real iconSize: satCfg.iconSize || 21
    readonly property var appIds: satCfg.applications || []

    function orbitFor(i) {
        if (!orbits || orbits.length === 0)
            return ({ radius: 1.5, eccentricity: 0.0, inclination: 0, node: 0, speed: 0.07, phase: 0.0 });
        var o = orbits[i % orbits.length];
        return ({
            radius: o.radius,
            eccentricity: o.eccentricity === undefined ? 0.0 : o.eccentricity,
            inclination: o.inclination === undefined ? 0.0 : o.inclination,
            node: o.node === undefined ? 0.0 : o.node,
            speed: o.speed === undefined ? 0.07 : o.speed,
            phase: (o.phase === undefined ? 0.0 : o.phase) + i * 1.31
        });
    }

    OrbitalController {
        id: ctl
        focusSpeed: motionCfg.focusSpeedFactor === undefined ? 0.45 : motionCfg.focusSpeedFactor
        focusYaw: motionCfg.systemYawOnFocus === undefined ? 9.0 : motionCfg.systemYawOnFocus
        motion: motionCfg.intensity === undefined ? 1.0 : motionCfg.intensity
    }

    ApplicationCatalog {
        id: catalog
        ids: root.appIds
        pageIds: satCfg.pages || []
        includeAllApps: satCfg.pageAllApps === undefined ? true : Boolean(satCfg.pageAllApps)
        pageSize: 7
    }

    ApplicationLauncher {
        id: launcher
    }

    PanelWindow {
        id: win

        anchors {
            top: true
            left: true
            bottom: true
        }
        implicitWidth: root.panelWidth
        color: "#00000000"
        visible: AppConfig.enabled
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        focusable: ctl.focused
        property real spinAngle: 0

        // Смена страницы приложений по клику на планету.
        function nextPageRequest() {
            if (catalog.pages.length < 2 || pageSwap.running)
                return;
            pageSwap.restart();
        }

        // Координаты видимых медальонов в координатах окна (для отладки/тестов).
        function targetsText() {
            var list = [s0, s1, s2, s3, s4, s5, s6];
            var out = [];
            for (var i = 0; i < list.length; i++) {
                var item = list[i];
                if (item.entry && item.opacity > 0.3)
                    out.push(Math.round(item.x + item.width / 2) + "," + Math.round(item.y + item.height / 2));
            }
            return out.join(";");
        }

        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "orbital"
        WlrLayershell.keyboardFocus: ctl.focused ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        // Ввод принимают только планета и медальоны, остальное прозрачно для кликов.
        mask: Region {
            Region {
                id: planetMask
                shape: RegionShape.Ellipse
                x: Math.round(scene.centerScreenX - scene.planetScreenRadius - 12)
                y: Math.round(scene.centerScreenY - scene.planetScreenRadius - 12)
                width: Math.round((scene.planetScreenRadius + 12) * 2)
                height: width
            }

            Region { shape: RegionShape.Ellipse; x: s0.hitX; y: s0.hitY; width: s0.hitSize; height: s0.hitSize }
            Region { shape: RegionShape.Ellipse; x: s1.hitX; y: s1.hitY; width: s1.hitSize; height: s1.hitSize }
            Region { shape: RegionShape.Ellipse; x: s2.hitX; y: s2.hitY; width: s2.hitSize; height: s2.hitSize }
            Region { shape: RegionShape.Ellipse; x: s3.hitX; y: s3.hitY; width: s3.hitSize; height: s3.hitSize }
            Region { shape: RegionShape.Ellipse; x: s4.hitX; y: s4.hitY; width: s4.hitSize; height: s4.hitSize }
            Region { shape: RegionShape.Ellipse; x: s5.hitX; y: s5.hitY; width: s5.hitSize; height: s5.hitSize }
            Region { shape: RegionShape.Ellipse; x: s6.hitX; y: s6.hitY; width: s6.hitSize; height: s6.hitSize }
        }

        AtmosphereHalo {
            anchors.fill: parent
            centerX: scene.centerScreenX
            centerY: scene.centerScreenY
            planetRadius: scene.planetScreenRadius
            glow: scene.glow
            intensity: scene.atmosphere
        }

        OrbitalScene {
            id: scene
            anchors.fill: parent
            planetDiameter: layout.planetDiameter || 264
            planetDetail: planetCfg.detail === undefined ? 1.0 : planetCfg.detail
            planetRotation: planetCfg.rotationSeconds || 210
            atmosphere: (planetCfg.atmosphere === undefined ? 1.0 : planetCfg.atmosphere) * (planetHover.containsMouse ? 1.18 : 1.0)
            glow: (planetCfg.glow === undefined ? 0.7 : planetCfg.glow) * (planetHover.containsMouse ? 1.15 : 1.0)
            centerOffsetX: layout.centerOffsetX || 12
            centerOffsetY: layout.centerOffsetY || 0

            Behavior on atmosphere {
                NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
            }
        }

        AtmosphereRim {
            anchors.fill: parent
            centerX: scene.centerScreenX
            centerY: scene.centerScreenY
            planetRadius: scene.planetScreenRadius
            glow: scene.glow
            intensity: scene.atmosphere
        }

        OrbitSystem {
            anchors.fill: parent
            orbits: root.orbits
            systemYaw: ctl.systemYaw
            focusBlend: ctl.focusBlend
            camZ: scene.camZ
            focal: scene.focal
            centerX: scene.centerScreenX
            centerY: scene.centerScreenY
            planetRadiusWorld: scene.planetWorldRadius
        }

        ParticleField {
            anchors.fill: parent
            clock: ctl.clock
            centerX: scene.centerScreenX
            centerY: scene.centerScreenY
            planetScreenRadius: scene.planetScreenRadius
            density: particleCfg.density === undefined ? 1.0 : particleCfg.density
            baseOpacity: particleCfg.opacity === undefined ? 0.42 : particleCfg.opacity
        }

        MouseArea {
            id: planetHover
            x: scene.centerScreenX - scene.planetScreenRadius
            y: scene.centerScreenY - scene.planetScreenRadius
            width: scene.planetScreenRadius * 2
            height: width
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: win.nextPageRequest()
        }

        Item {
            id: satLayer
            anchors.fill: parent
            enabled: !pageSwap.running

            Satellite {
                id: s0
                entry: catalog.entries.length > 0 ? catalog.entries[0] : null
                orbit: root.orbitFor(0)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s0.entry)
            }

            Satellite {
                id: s1
                entry: catalog.entries.length > 1 ? catalog.entries[1] : null
                orbit: root.orbitFor(1)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s1.entry)
            }

            Satellite {
                id: s2
                entry: catalog.entries.length > 2 ? catalog.entries[2] : null
                orbit: root.orbitFor(2)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s2.entry)
            }

            Satellite {
                id: s3
                entry: catalog.entries.length > 3 ? catalog.entries[3] : null
                orbit: root.orbitFor(3)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s3.entry)
            }

            Satellite {
                id: s4
                entry: catalog.entries.length > 4 ? catalog.entries[4] : null
                orbit: root.orbitFor(4)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s4.entry)
            }

            Satellite {
                id: s5
                entry: catalog.entries.length > 5 ? catalog.entries[5] : null
                orbit: root.orbitFor(5)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s5.entry)
            }

            Satellite {
                id: s6
                entry: catalog.entries.length > 6 ? catalog.entries[6] : null
                orbit: root.orbitFor(6)
                clock: ctl.clock
                spin: win.spinAngle
                planetWorldRadius: scene.planetWorldRadius
                camZ: scene.camZ
                focal: scene.focal
                centerX: scene.centerScreenX
                centerY: scene.centerScreenY
                systemYaw: ctl.systemYaw
                focusBlend: ctl.focusBlend
                focusSpeed: ctl.focusSpeed
                baseSize: root.satSize
                iconSize: root.iconSize
                onActivated: launcher.launch(s6.entry)
            }
        }

        // Смена страницы: медальоны раскручиваются, быстро набирают скорость
        // и плавно замедляются, затем приложения подменяются. Угол за полный
        // цикл кратен 2π, поэтому сброс spinAngle в 0 не даёт скачка.
        SequentialAnimation {
            id: pageSwap

            // Разгон и торможение стыкуются по скорости: InQuad заканчивает
            // на 2*1.28π/0.32 = 8π рад/с, OutQuad начинает с той же скорости
            // 2*(6-1.28)π/1.18 = 8π рад/с. Три полных оборота за 1.5 с,
            // пик ~4 об/с, затем долгое плавное замедление.
            NumberAnimation {
                target: win
                property: "spinAngle"
                to: Math.PI * 1.28
                duration: 320
                easing.type: Easing.InQuad
            }

            NumberAnimation {
                target: win
                property: "spinAngle"
                to: Math.PI * 6
                duration: 1180
                easing.type: Easing.OutQuad
            }

            NumberAnimation {
                target: satLayer
                property: "opacity"
                to: 0.0
                duration: 90
                easing.type: Easing.InQuad
            }

            ScriptAction {
                script: {
                    catalog.nextPage();
                    win.spinAngle = 0;
                }
            }

            NumberAnimation {
                target: satLayer
                property: "opacity"
                to: 1.0
                duration: 200
                easing.type: Easing.OutCubic
            }
        }

        // Номер страницы под планетой; при наведении подсказывает, что клик
        // листает установленные приложения.
        Text {
            id: pager
            visible: catalog.pages.length > 1
            z: 10
            x: Math.round((win.width - width) / 2)
            y: 56
            text: planetHover.containsMouse
                ? "ещё приложения · " + (catalog.page + 1) + " / " + catalog.pages.length
                : (catalog.page + 1) + " / " + catalog.pages.length
            color: planetHover.containsMouse ? "#B8BEC3" : "#777E83"
            font.pixelSize: 10
            font.letterSpacing: 1.6

            Behavior on color { ColorAnimation { duration: 160 } }
        }

        Shortcut {
            sequence: "Escape"
            context: Qt.WindowShortcut
            enabled: ctl.focused
            onActivated: ctl.exitFocus()
        }
    }

    // IPC для отладки и скриптов:
    //   qs -p ~/.local/share/orbital ipc call orbital launch 0
    //   qs -p ~/.local/share/orbital ipc call orbital apps
    IpcHandler {
        target: "orbital"

        function launch(index: int): bool {
            return launcher.launch(catalog.entries[index]);
        }

        function apps(): string {
            return catalog.entries.map(function(e) { return e ? e.name : "?"; }).join(", ");
        }

        function focus(): bool {
            ctl.toggleFocus();
            return ctl.focused;
        }

        function targets(): string {
            return win.targetsText();
        }

        function next(): bool {
            win.nextPageRequest();
            return true;
        }

        function page(): string {
            return (catalog.page + 1) + "/" + catalog.pages.length;
        }

        function pages(): int {
            return catalog.pages.length;
        }
    }
}
