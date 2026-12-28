# ORBITAL

Процедурный 3D-лаунчер для левой части рабочего стола. Отдельный
Quickshell-конфиг: обсидиановая планета, атмосфера и три эллиптические
орбиты с медальонами приложений. Живёт на слое `WlrLayer.Bottom`, поэтому
обычные окна его перекрывают, а прозрачные области не перехватывают клики.

![Рабочий стол](preview-desktop.png)

## Что внутри

- `OrbitalLauncher.qml` — корень: `PanelWindow`, маска ввода, планета,
  спутники, IPC.
- `Scene/` — `View3D` c `Shaded`-материалом планеты, атмосфера, кольца
  орбит, частицы, медальоны (`Satellite.qml`).
- `Shaders/` — фрагментные шейдеры планеты и короны.
- `Services/` — чтение `.desktop`-файлов и запуск приложений,
  `OrbitalController` (фокус, часы сцены).
- `Configuration/` — загрузчик настроек и локальные значения по умолчанию.
- `bar/`, `guide/` — бар-пилюля и вкладка настроек для Serpantinum.
- `install.sh`, `patch_orbital.py`, `orbital.service` — установка.

Планета и орбиты считаются в реальном времени; кадры обновляются 30 раз в
секунду, поэтому в покое процесс почти не нагружает CPU.

## Требования

- Quickshell 0.3.2+ (проверено на 0.3.2 из Arch).
- Qt 6 с `QtQuick3D`, `QtQuick3D.Helpers`, `QtQuick.Particles3D`,
  `QtQuick.Effects`; OpenGL-контекст Wayland-композитора.
- Композитор с `wlr-layer-shell` (Hyprland/Sway и совместимые).
- Serpantinum — по желанию: без него ORBITAL запускается вручную и берёт
  настройки из `Configuration/settings.json`.

## Установка

```bash
bash ui/orbital/install.sh
```

Скрипт идемпотентен. Он:

1. копирует конфиг в `~/.local/share/orbital`;
2. кладёт вкладку `guide/orbital/OrbitalTab.qml` и бар-фейсы
   `bar/faces/orbital/` в Serpantinum;
3. патчит `guide/GuidePopup.qml` (пункт «ORBITAL»), `bar/BarModuleRegistry.qml`
   (типы `pill`/`status`) и `~/.config/serpantinum/settings.json` (секция
   `orbital`); `bar.modules` не трогает — пилюлю вы добавляете сами;
4. ставит user-unit `orbital.service` и включает автозапуск, если
   `orbital.autostart = true`;
5. перезапускает ORBITAL и перезагружает Serpantinum.

Каждый изменённый файл получает бэкап `*.bak.lifeless.<timestamp>`.

Пути можно переопределить переменными окружения: `SERP_DIR`, `SERP_ROOT`,
`ORBITAL_DIR`, `CONFIG`.

## Управление

```bash
# systemd user unit
systemctl --user status orbital.service
systemctl --user restart orbital.service
systemctl --user enable|disable orbital.service    # автозапуск

# без Serpantinum
qs -p ~/.local/share/orbital
```

IPC (полезно для скриптов и отладки):

```bash
qs -p ~/.local/share/orbital ipc call orbital apps      # приложения текущей страницы
qs -p ~/.local/share/orbital ipc call orbital launch 1  # запустить медальон 1
qs -p ~/.local/share/orbital ipc call orbital next      # следующая страница
qs -p ~/.local/share/orbital ipc call orbital page      # например, 2/16
qs -p ~/.local/share/orbital ipc call orbital pages     # число страниц
qs -p ~/.local/share/orbital ipc call orbital focus     # войти/выйти из фокуса
qs -p ~/.local/share/orbital ipc call orbital targets   # координаты видимых медальонов
```

### Рабочий стол

- клик по медальону — запустить приложение;
- клик по планете — листнуть страницу приложений: медальоны гаснут,
  на орбитах появляются следующие, номер страницы виден сверху панели;
- клики вне планеты и медальонов проходят в окна под ORBITAL.

Режим фокуса (система поворачивается, окно забирает клавиатуру) остался
доступен через IPC `focus`; `Escape` выходит из него.

### Бар-пилюля

Пилюля не добавляется в бар автоматически: включите модуль **ORBITAL** в
редакторе бара, когда она понадобится (тип уже зарегистрирован).

![Меню](preview-menu.png)

- ЛКМ — компактное меню: «Остановить/Запустить», «Перезапустить»,
  «Настройки ORBITAL»;
- ПКМ — сразу вкладка «ORBITAL» в настройках;
- СКМ — перезапуск.

### Вкладка настроек

![Настройки](preview-settings.png)

Настройки → «ORBITAL». Переключатели «Запущен» и «Автозапуск» управляют
systemd-юнитом, «Перезапустить» поднимает процесс заново. Остальные
параметры применяются на лету: ORBITAL опрашивает
`~/.config/serpantinum/settings.json` раз в 800 мс.

## Конфигурация

Источник истины — секция `orbital` в `~/.config/serpantinum/settings.json`.
Если её нет, используется `Configuration/settings.json` из каталога ORBITAL
(глубокое слияние: локальные значения — база, секция Serpantinum — поверх).
Путь можно подменить через `QS_ORBITAL_SETTINGS=/path/to/settings.json`.

```json
{
  "enabled": true,
  "autostart": true,
  "layout": {
    "panelWidth": 600,
    "planetDiameter": 268,
    "centerOffsetX": 36,
    "centerOffsetY": 18,
    "bottomClearance": 118
  },
  "planet": {
    "detail": 1.0,
    "rotationSeconds": 210,
    "atmosphere": 1.0,
    "glow": 0.72
  },
  "orbits": [
    { "radius": 1.40, "eccentricity": 0.10, "inclination": 17,  "node": 16,  "speed": 0.085, "phase": 0.55 },
    { "radius": 1.64, "eccentricity": 0.16, "inclination": -33, "node": 61,  "speed": 0.062, "phase": 2.40 },
    { "radius": 1.88, "eccentricity": 0.07, "inclination": 51,  "node": -22, "speed": 0.046, "phase": 4.15 }
  ],
  "satellites": {
    "size": 40,
    "iconSize": 21,
    "pageAllApps": true,
    "applications": [
      "firefox",
      "org.gnome.Nautilus",
      "code",
      "discord",
      "org.telegram.desktop",
      "md.obsidian.Obsidian",
      "org.torproject.torbrowser-launcher"
    ]
  },
  "particles": { "density": 1.0, "opacity": 0.42 },
  "motion": { "intensity": 1.0, "focusSpeedFactor": 0.45, "systemYawOnFocus": 9.0 }
}
```

| Ключ | Смысл |
|---|---|
| `enabled` | показывать слой ORBITAL (снимается/ставится на лету) |
| `autostart` | включать `orbital.service` при входе |
| `layout.panelWidth` | ширина окна слева, px |
| `layout.planetDiameter` | диаметр планеты, px |
| `layout.centerOffsetX/Y` | сдвиг системы от центра панели, px |
| `layout.bottomClearance` | запас снизу под док, px |
| `planet.detail` | детализация рельефа |
| `planet.rotationSeconds` | секунд на полный оборот |
| `planet.atmosphere` / `glow` | яркость лимба и короны |
| `orbits[]` | `radius` (в радиусах планеты), `eccentricity`, `inclination`, `node`, `speed`, `phase` |
| `satellites.size` / `iconSize` | диаметр медальона и иконки, px |
| `satellites.applications` | id `.desktop`-файлов **без** `.desktop`, по одному на медальон; это первая страница |
| `satellites.pageAllApps` | `true` — клик по планете листает остальные установленные приложения по 7; `false` — только `applications` |
| `satellites.pages` | свои страницы: массив массивов id, важнее `pageAllApps` (например `[["kitty","steam"]]`) |
| `particles.density` / `opacity` | плотность и прозрачность пыли |
| `motion.*` | скорость орбит в фокусе и угол поворота системы |

Приложения ищутся только точным `DesktopEntries.byId`. Если `.desktop` ещё
не загрузился, ORBITAL повторяет попытку; неверный id остаётся пустым
медальоном, случайное приложение не подставляется.

### Страницы приложений

Первая страница — `satellites.applications` (до 7 медальонов). Дальше:

1. если задан `satellites.pages`, показываются эти списки по порядку;
2. иначе при `pageAllApps: true` — остальные установленные `.desktop`-файлы
   по 7 штук, отсортированные по имени, без `noDisplay` и без повторов;
3. иначе страница одна, и клик по планете ничего не делает.

Клик по планете запускает смену страницы: медальоны раскручиваются,
быстро набирают скорость и плавно замедляются (два этапа: ~0.3 с разгон,
~1.2 с торможение, скорости на стыке совпадают), затем старый набор коротко гаснет, каталог подставляет
следующий список, и новые медальоны проявляются. Полный угол раскрутки
кратен 2π, поэтому сброс не даёт скачка позиций. Во время перехода клики
по медальонам заблокированы. Сверху панели показывается `N / total`; при
наведении на планету подпись меняется на «ещё приложения · N / total».
Текущая страница не сбрасывается, когда Serpantinum перезаписывает
`settings.json`; если страниц стало меньше, индекс сам сдвигается в
допустимый диапазон.

![Вторая страница](preview-page2.png)

## Как устроено

- Окно — `PanelWindow` шириной `panelWidth`, на всю высоту, слева,
  `exclusiveZone: 0`, `WlrLayer.Bottom`, `namespace: "orbital"`.
- Ввод ограничен маской `Region`: эллипс планеты и эллипсы медальонов.
  Всё остальное прозрачно для кликов.
- Планета — `View3D` с `CustomMaterial shadingMode: Shaded`; рельеф и свет
  считаются во фрагментном шейдере, без кастомного vertex shader.
- Атмосфера и корона — 2D Canvas поверх `View3D`, поэтому не зависят от
  глубины 3D-сцены.
- Спутники — 2D-медальоны с настоящими иконками; их экранные координаты
  проецируются из 3D-орбит (`OrbitalMath.js`). Позади планеты медальон
  скрывается.
- Клик по медальону вызывает `ApplicationLauncher.launch(entry)`
  (`DesktopEntry.execute()`).
- Клик по планете листает страницы каталога (`ApplicationCatalog`):
  избранное из настроек, затем `satellites.pages` или остальные
  установленные приложения по 7. Смена страницы — `SequentialAnimation`:
  разгон `InQuad` → торможение `OutQuad` (угол 6π, скорости стыкуются) →
  короткое затухание → `nextPage()` → проявление, а не поворот всей системы.

## Отключение и удаление

Мягко выключить, не удаляя интеграцию:

```bash
# в настройках Serpantinum выключить «Запущен» или:
python3 - <<'PY'
import json
p='/home/solver/.config/serpantinum/settings.json'
d=json.load(open(p)); d['orbital']['enabled']=False
json.dump(d,open(p,'w'),ensure_ascii=False,indent=2)
PY
```

Слой исчезнет без перезапуска. Полное удаление:

```bash
systemctl --user disable --now orbital.service
rm -f ~/.config/systemd/user/orbital.service
systemctl --user daemon-reload
rm -rf ~/.local/share/orbital
```

Патчи Serpantinum (`GuidePopup.qml`, `BarModuleRegistry.qml`,
`settings.json`) восстанавливаются из `*.bak.lifeless.<timestamp>` или
вручную: достаточно убрать пункт вкладки, запись `"orbital"` в реестре и
модуль из `bar.modules`.

## Диагностика

```bash
journalctl --user -u orbital.service -n 80 --no-pager
f=$(ls -t /run/user/1000/quickshell/by-id/*/log.qslog | head -1)
strings -n 5 "$f" | grep -iE 'orbital|ReferenceError|TypeError'
```

- «ORBITAL не поднялся» — смотрите журнал юнита: обычно ошибка QML после
  правки шейдера/сцены.
- Вкладка есть, но слой не виден — проверьте `orbital.enabled` и
  `systemctl --user is-active orbital.service`.
- Приложения не запускаются — проверьте id в `satellites.applications`
  (`DesktopEntries.byId` без `.desktop`) и лог `launch`.
- После обновления файлов нужен `systemctl --user restart orbital.service`;
  смена настроек перезапуска не требует.

## Ограничения

- IPv6, TUN и системный прокси к ORBITAL не относятся — это лаунчер.
- Медальоны не перетаскиваются и не сортируются мышью; порядок задаётся
  списком приложений.
- Прозрачность и позиция рассчитаны на один монитор; на нескольких экранах
  окно создаётся на каждом, но композиция не адаптируется.
- Интеграция патчит файлы Serpantinum (с бэкапами) и требует повторного
  `install.sh` после обновления Serpantinum.
