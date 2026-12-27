# Afterglow для Windows

Тот же Afterglow, тот же QML, что и на Linux. На Linux его запускает Quickshell;
под Windows Quickshell нет, поэтому здесь маленький хост на PySide6, который сам
предоставляет нужные типы Quickshell (`Process`, `FileView`, `FloatingWindow`,
`PanelWindow`, `Mpris`…) и запускает `shell.qml` без изменений.

Два режима, переключаются на лету (настройки → «Плеер» → «Где показывать», значок в
трее или `Afterglow.exe mode`):

- **Окно**: безрамочное стеклянное окно (акрил Windows 11 за полупрозрачными
  частями), перетаскивается за пустое поле, меняет размер за края.
- **Обои**: то же окно рисуется на рабочем столе под иконками, на весь монитор, где
  оно было. Клики туда попадают в рабочий стол, поэтому управление идёт через трей,
  медиаклавиши и команды.

Подсветка краёв экрана — отдельное прозрачное окно поверх всех, сквозь которое
проходят клики.

## Запуск из исходников

```bash
pip install -r windows/requirements.txt
```

```bash
python windows/afterglow.py
```

```bash
python windows/afterglow.py --mode wallpaper
```

Команды работающему Afterglow (то же, что `afterglow ipc call` на Linux):

```bash
python windows/afterglow.py toggle
```

`toggle`, `next`, `previous`, `glow`, `lyrics` — плеер и вид;
`window`, `wallpaper`, `mode` — режим (`mode` переключает); `show`, `quit`.

## Сборка в Afterglow.exe

```bash
python windows/build.py
```

Получится `windows/dist/Afterglow/Afterglow.exe` (папка целиком, Python на целевой
машине не нужен: вспомогательные скрипты запускаются через сам exe, `--py`).
`yt-dlp.exe` и `ffmpeg.exe` берутся из PATH (`winget install yt-dlp ffmpeg`) или
кладутся в `windows/bin/` перед сборкой — тогда попадут внутрь.

Автозапуск включается галочкой в меню трея.

## Что откуда берётся на Windows

| Linux (Quickshell) | Windows (этот хост) |
|---|---|
| MPRIS (D-Bus) | системные медиасессии (GSMTC): Spotify, браузеры, Яндекс Музыка, Медиаплеер, AIMP… |
| cava (PipeWire) | `sysutil.py spectrum`: захват того, что играет в колонках (numpy + soundcard) |
| `sh`, `du`, `find`, `curl` | `sysutil.py` (только стандартная библиотека) |
| `~/.config/afterglow` | `%APPDATA%\afterglow` |
| `~/.local/share/afterglow` | `%APPDATA%\afterglow` |
| `~/.cache/afterglow` | `%LOCALAPPDATA%\afterglow\cache` |
| слой Wayland Overlay | окно поверх всех, прозрачное для мыши |
| размытие Hyprland | акрил DWM (Windows 11 22H2+) |
| `afterglow ipc call …` | `Afterglow.exe <команда>` (локальный сокет) |

Общий код спрашивает платформу у синглтона `Platform.qml`: пути, команды,
режим окна. На Linux он отдаёт ровно те же команды, что были раньше.

## Переменные окружения

- `AFTERGLOW_BACKDROP` — `acrylic` (по умолчанию), `mica`, `none`.
- `AFTERGLOW_RHI` — графика: `d3d11`, `d3d12`, `opengl`, `vulkan`, `software`.
  Если прозрачные окна выходят чёрными, попробовать `opengl`.
- `AFTERGLOW_WALLPAPER_LAYERED=0` — если в режиме обоев на Windows 11 24H2+ окно не видно.
- `AFTERGLOW_DEBUG=1` — журнал процессов, файлов и медиасессий в консоль.
- Для разработки на Linux: `AFTERGLOW_PLATFORM=windows` прогоняет Windows-ветки
  (пути из `APPDATA`/`LOCALAPPDATA`, `sysutil.py`); `AFTERGLOW_FAKE_WALLPAPER=1`
  включает грубую имитацию режима обоев; `AFTERGLOW_SNAPSHOT=out.png` сохраняет
  окно через 5 с и выходит.

## Пока не сделано / не проверено на настоящей Windows

Хост проверен на Linux (PySide6 6.12): приложение целиком загружается, рисуется на
GPU, сохраняет настройки, отвечает на команды; Windows-ветки `sysutil.py`
прогнаны там же. Код, который говорит с самой Windows, на Windows ещё не запускался:

- медиасессии (`host/qs_mpris.py`): разбор позиции и обложки может потребовать
  правок под версию пакетов `winrt-*`;
- режим обоев (`host/winapi.py`): на 24H2 у Explorer новая раскладка окон рабочего
  стола, возможно, придётся подстроить;
- акрил под прозрачным окном Qt и прозрачность подсветки на D3D11.

Чего нет совсем:

- **Клики по обоям.** Чтобы рабочий стол-обои отвечал на мышь, нужен перехват мыши
  (как у Lively / Wallpaper Engine). Пока — трей, клавиши, команды.
- **Spotify Connect / `spotify:track:` текущего трека.** Медиасессии Windows не
  отдают id трека и адрес страницы: лайки Spotify и определение сайта во вкладке
  браузера (VK, YouTube Music) работают только через собственную очередь Afterglow.
- **Подсветка за полноэкранными окнами.** На Linux она уходит под полноэкранное
  окно Hyprland; на Windows пока всегда сверху (выключается в настройках).
- **Громкость плеера.** У медиасессий её нет; громкость своей очереди работает.
