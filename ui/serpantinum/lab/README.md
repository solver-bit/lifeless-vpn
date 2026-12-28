# Lab: большая VPN-кнопка для системной панели

`SystemPanelVpnAction.qml` — эксперимент для `syspanel/SystemPanelQuickActions.qml`.
Это не автопатч и не часть `install.sh`: файл копируется и вставляется вручную.

Кнопка использует установленные в Serpantinum `VpnState`, `ThemeBackend`,
`GlassFill` и `Sounds`, поэтому ничего из них копировать в `lab/` не нужно.

## Что делает кнопка

- показывает состояние `VpnState`: `off`, `connecting`, `on`, `disconnecting`,
  `error`;
- при `on` снизу поднимается белая заливка, иконка становится тёмной;
- при `connecting` заливка «дышит» у нижней кромки, точка статуса —
  персиковая;
- при `error` — красная рамка, красная иконка и красная точка;
- левый клик: звук `system/quick_click.wav` и `VpnState.toggle()`;
- правый клик только испускает сигнал `rightClicked()` — действие задаётся
  вызывающей стороной (см. необязательный блок ниже);
- hover/press scale, `GlassFill`, `pulse` — те же приёмы, что у
  `QuickActionBtn` в `SystemPanelQuickActions.qml`.

Геометрия: при ширине системной панели 500 px и шести кнопках в ряду
получается примерно `76×73` — как у штатных `QuickActionBtn` (высота 73).

## Требования

Установленный Serpantinum:

```bash
SERP=~/.local/share/serpantinum/src/quickshell
test -f "$SERP/Shell.qml" && echo "Serpantinum найден"
grep -n '^singleton VpnState' "$SERP/qmldir"
grep -n '^GlassFill ' "$SERP/reusables/qmldir"
```

Должны найтись `singleton VpnState` и `GlassFill`. Если `VpnState` нет —
сначала установите VPN-интеграцию (`ui/serpantinum/install.sh`), иначе кнопка
будет всё время в `off`.

**Важно:** `VpnState` управляет реальными systemd user units
`lifeless-vpn.service` / `lifeless-vpn-tcp.service`. Первый клик по кнопке
действительно запустит или остановит VPN. Перед проверкой посмотрите:

```bash
systemctl --user is-active lifeless-vpn.service
systemctl --user is-active lifeless-vpn-tcp.service
```

## Установка вручную

### 1. Бэкап

```bash
cd ~/.local/share/serpantinum/src/quickshell/syspanel
stamp="$(date +%Y%m%d-%H%M%S)"
cp -a SystemPanelQuickActions.qml "SystemPanelQuickActions.qml.bak.lifeless.$stamp"
cp -a qmldir "qmldir.bak.lifeless.$stamp"
```

### 2. Скопировать файл

```bash
LAB=/home/solver/lifelessproto/ui/serpantinum/lab
cp "$LAB/SystemPanelVpnAction.qml" \
   ~/.local/share/serpantinum/src/quickshell/syspanel/SystemPanelVpnAction.qml
```

Файл должен лежать именно в `syspanel/`, рядом с `SystemPanelQuickActions.qml`:
тогда `import "../"` и `import "../reusables"` указывают на корень Serpantinum
и его `reusables`. В `vpn/` или в `lab/` копировать для работы не нужно.

### 3. Зарегистрировать тип в `syspanel/qmldir`

Quickshell ищет компоненты каталога через `syspanel/qmldir`; одного соседнего
файла недостаточно. Добавьте в конец
`~/.local/share/serpantinum/src/quickshell/syspanel/qmldir` строку:

```text
SystemPanelVpnAction 1.0 SystemPanelVpnAction.qml
```

Команда с защитой от дубля:

```bash
cd ~/.local/share/serpantinum/src/quickshell/syspanel
grep -q '^SystemPanelVpnAction ' qmldir || \
  printf '\nSystemPanelVpnAction 1.0 SystemPanelVpnAction.qml\n' >> qmldir
```

Без этой строки в рантайме будет
`SystemPanelVpnAction is not a type`, и кнопка не появится. `singleton` здесь
не нужен: это обычный компонент, а не singleton.

### 4. Вставить кнопку в RowLayout

Откройте
`~/.local/share/serpantinum/src/quickshell/syspanel/SystemPanelQuickActions.qml`.

Найдите начало `RowLayout` (строки с `spacing: view.panel.s(6)`) и блок
`QuickActionBtn { id: nightLightBtn ... }`. Вставьте между ними:

```qml
        SystemPanelVpnAction {
            id: vpnAction
            panel: view.panel
        }
```

Должно получиться:

```qml
    RowLayout {
        anchors.fill: parent
        spacing: view.panel.s(6)

        SystemPanelVpnAction {
            id: vpnAction
            panel: view.panel
        }

        QuickActionBtn {
            id: nightLightBtn
            ...
```

Позиция в ряду любая: перенесите блок целиком, если VPN нужен, например,
последним.

### 5. Перезагрузить Serpantinum

```bash
~/.local/share/serpantinum/src/scripts/reload.sh
```

Если reload не сработал:

```bash
qs -p ~/.local/share/serpantinum/src/quickshell/Shell.qml ipc call main forceReload
```

Либо перезапустите Serpantinum штатным способом (`serpantinumd restart`).

### 6. Открыть системную панель

```bash
~/.local/share/serpantinum/src/scripts/qs_manager.sh toggle system
```

Или кликните по батарее/часам в баре, как обычно.

## Как проверить вручную

Если VPN уже включён, первый клик даст `on → disconnecting → off` (белая
заливка сливается вниз, точка персиковая), второй — `off → connecting → on`.

1. Панель открыта. В ряду быстрых кнопок первой (или там, куда вы вставили
   блок) появилась квадратная кнопка со щитом. Она не вылезает за ряд и не
   ломает ширину остальных пяти кнопок.
2. **Off:** тёмная кнопка, серая иконка щита, точка статуса скрыта.
3. **Connecting:** после клика из `off` точка становится персиковой, у нижней
   кромки пульсирует белая заливка. Если включён liquid glass, дополнительно
   виден `GlassFill` pulse.
4. **On:** белая заливка занимает всю кнопку, щит становится тёмным
   (`ThemeBackend.crust`), точка — зелёная.
5. **Error:** если unit не стартует, появляется красная рамка, красная иконка
   и красная точка. Проверьте:
   ```bash
   systemctl --user status lifeless-vpn.service
   journalctl --user -u lifeless-vpn.service -n 50 --no-pager
   ```
6. **Hover/press:** при наведении кнопка чуть увеличивается (1.01), при
   нажатии — сжимается (0.95); слышен `system/quick_click.wav`.
7. **Звук:** если звука нет, проверьте `Sounds` и файл
   `~/.local/share/serpantinum/src/assets/sounds/system/quick_click.wav`.
8. **Правый клик:** по умолчанию ничего не делает. Это ожидаемо.

Проверка синтаксиса после копирования:

```bash
qmllint ~/.local/share/serpantinum/src/quickshell/syspanel/SystemPanelVpnAction.qml
```

В проекте много штатных предупреждений (`unqualified access`, `dead code`);
важны ошибки парсинга и `is not a type`, а не общий шум qmllint.

### Необязательно: правый клик открывает VPN-поповер

Если хочется, чтобы правый клик по кнопке открывал существующий поповер
Lifeless, добавьте обработчик в тот же блок:

```qml
        SystemPanelVpnAction {
            id: vpnAction
            panel: view.panel
            onRightClicked: {
                view.panel.closeAnim.start();
                Quickshell.execDetached(["bash",
                    Caching.serpantinumDir + "/scripts/qs_manager.sh",
                    "toggle", "vpn"]);
            }
        }
```

`SystemPanelQuickActions.qml` уже импортирует `Quickshell`, а `Caching` —
singleton Serpantinum, поэтому дополнительных импортов не нужно.

## Откат

Вариант 1 — восстановить последние бэкапы и удалить новый файл:

```bash
cd ~/.local/share/serpantinum/src/quickshell/syspanel
ls -1t SystemPanelQuickActions.qml.bak.lifeless.* qmldir.bak.lifeless.*
# подставьте нужный timestamp из списка:
cp -a SystemPanelQuickActions.qml.bak.lifeless.<timestamp> SystemPanelQuickActions.qml
cp -a qmldir.bak.lifeless.<timestamp> qmldir
rm -f SystemPanelVpnAction.qml
~/.local/share/serpantinum/src/scripts/reload.sh
```

Вариант 2 — вручную удалить блок `SystemPanelVpnAction { ... }` из
`SystemPanelQuickActions.qml` и строку
`SystemPanelVpnAction 1.0 SystemPanelVpnAction.qml` из `syspanel/qmldir`.
Файл `SystemPanelVpnAction.qml` можно оставить: пока он нигде не
инстанцируется, он ничего не меняет.

`settings.json` и `install.sh` при установке этой кнопки не меняются. Меняются
только `SystemPanelQuickActions.qml`, `syspanel/qmldir` и новый
`SystemPanelVpnAction.qml`; для первых двух в шаге 1 сделаны бэкапы. Никаких
автоматических патчей README не выполняет.

## Если что-то не так

- **`SystemPanelVpnAction is not a type`** — нет строки в `syspanel/qmldir`
  или файл лежит не в `syspanel/`. Проверьте:
  ```bash
  grep -n '^SystemPanelVpnAction ' \
    ~/.local/share/serpantinum/src/quickshell/syspanel/qmldir
  ls -l ~/.local/share/serpantinum/src/quickshell/syspanel/SystemPanelVpnAction.qml
  ```
  После добавления строки нужен reload.
- **`VpnState is not defined`** — singleton не установлен:
  `grep -n '^singleton VpnState' ~/.local/share/serpantinum/src/quickshell/qmldir`.
  Переустановите VPN-интеграцию.
- **`ThemeBackend`/`GlassFill` не найдены** — файл лежит не в `syspanel/`;
  относительные импорты `../` и `../reusables` рассчитаны только на этот
  уровень.
- **Кнопка всегда `off`** — `VpnState` опрашивает статус раз в 1.2 с.
  Проверьте `systemctl --user is-active ...` и
  `curl -s http://127.0.0.1:9999/`.
- **Кнопка `error` после клика** — смотрите
  `systemctl --user status lifeless-vpn.service` и журнал unit'а; это не
  ошибка QML.
