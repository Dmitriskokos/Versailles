# Versailles Basalt для Windows

Экспериментальный режим запуска с параметром `--basalt-local`. Обычная сборка без параметра сохраняет прежнее поведение. Используются общие настройки и сохранённый в диспетчере учётных данных Windows ключ. Одновременно запускайте только одну версию.

1. Включите Vision в Basalt Studio и запустите API для одной модели Qwen4.
2. На вкладке «Текст» добавьте «Совместимый с OpenAI» с адресом `http://127.0.0.1:8080/v1`, моделью `basalt` и текущим ключом из Monitor. При смене ключа обновите его здесь же.
3. В разделе «Голос» убедитесь, что TinyASR готова. Отключите «Отвечать только текстом». Выберите модель озвучки, затем голос и нажмите «Прослушать пример». По умолчанию используется Бая. Также доступны два голоса Ксении, Айдар и Евгений. Режим простых команд отключает и Qwen4.
4. После первичной настройки запустите помощника через versailles_voice.py. При каждом ручном запуске включается фоновое прослушивание (--hands-free). Перед первой командой дождитесь надписи «Джарвис · слушаю». Скажите одной фразой «Джарвис, открой калькулятор». Помощник определяет конец фразы по тишине, во время обработки новые команды пропускает. Запись звука на диск для этого режима не нужна.
5. Щёлкните по тексту панели, нажмите F8, если клавиша указана на панели, или скажите «Джарвис, пауза». Дождитесь надписи «Пауза». Для возобновления нажмите F8 либо щёлкните по панели. Точка слева служит для перемещения. При блокировке компьютера прослушивание ставится на паузу. Голос не проверяется на принадлежность владельцу, поэтому при разговоре с другими людьми или воспроизведении видео лучше ставить на паузу.

## Сборка

Нужны Windows x64, Visual Studio Build Tools 2022 с C++, Windows SDK, Swift 6.4.4, Rust для Windows MSVC и Python 3.12. Из корня репозитория выполните в PowerShell

```powershell
.\scripts\build-windows.cmd build --build-system native -c debug --product VersaillesWinApp -j 12 -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
.\scripts\build-windows.cmd test --build-system native --filter BasaltDecisionProviderTests
```

Разместите сборку в `%LOCALAPPDATA%\VersaillesBasalt`. Все относительные пути ниже указаны от этой папки. Веса и исполняемые файлы в репозиторий не входят.

- Скопируйте `.build/x86_64-unknown-windows-msvc/debug/VersaillesWinApp.exe` в `app-ru/VersaillesBasalt.exe`. Рядом разместите DLL из Swift Runtimes/usr/bin, AppIcon.ico, LICENSE, NOTICE и файл versailles.f16 из Resources/NameSound.
- Скопируйте `tools/versailles_voice.py`, `tools/voice_catalog.py`, `tools/voice_worker.py` и `tools/basalt_probe.py` в корень папки сборки.

### Распознавание

Возьмите исходники [TinyASR с ABI 10](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84). В Cargo.toml в секции [lib] укажите `crate-type = ["rlib", "cdylib"]`. В папке исходников TinyASR выполните `cargo build --offline --features c-api --lib --release`. Скопируйте `target/release/tinyasr.dll` и лицензию TinyASR (под именем TinyASR-LICENSE) в app-ru. Распакуйте туда же `models/en-ru-uk.tzf.gz` и `models/silero_vad.onnx.gz`. Программа ожидает файлы en-ru-uk.tzf и silero_vad.onnx без сжатия. Для фонового режима нужны все три файла модели и библиотеки.

### Озвучка

Проверьте условия использования [Silero TTS](https://github.com/snakers4/silero-models). Сохраните [русскую модель 5.5](https://models.silero.ai/models/tts/ru/v5_5_ru.pt) в `speech-models/v5_5_ru.pt`. Перед загрузкой скрипт сверяет SHA-256 с зафиксированным значением. Выполните в папке сборки

```powershell
py -3.12 -m venv speech-ru
.\speech-ru\Scripts\python.exe -m pip install torch==2.16.0 --index-url https://download.pytorch.org/whl/cpu
.\speech-ru\Scripts\python.exe -m pip install numpy num2words==0.5.14
.\speech-ru\Scripts\python.exe versailles_voice.py --check-voice
.\speech-ru\Scripts\python.exe versailles_voice.py --check
```

Первая проверка синтезирует звук и распознаёт искусственную команду без обращения к Qwen. Вторая дополнительно проверяет Basalt на тестовом изображении и тексте. Команды на рабочем столе не выполняются. Код возврата 0 означает успех. При ошибке 401 скопируйте текущий ключ из Basalt Studio → Monitor и сохраните его в «Модели → Текст → Basalt Qwen4 → Настроить». Если Basalt создаёт новый ключ при каждом запуске, этот шаг придётся повторять.

Запуск без терминала — `speech-ru\Scripts\pythonw.exe versailles_voice.py`. Служба озвучки работает на случайном порту 127.0.0.1 до выхода из приложения. Синтез выполняется на процессоре, частота звука 24 кГц.

### Дополнительные модели для Джарвиса

Откройте «Настройки → Голос → Модель озвучки». Смена модели выбирает её первый вариант. В списке «Голос и интонация» можно изменить его. Выбор сохраняется автоматически. Кнопка «Прослушать пример» воспроизводит подготовленную фразу. При запуске голосового ответа синтезируется новый текст.

| Модель | Варианты в этой сборке |
| --- | --- |
| [Blue TTS V3](https://huggingface.co/notmax123/BlueV3-onnx) | Майя, Ноа, Адам |
| [Mat TTS V1](https://huggingface.co/matreek/mat-tts-v1) | Света, Маша, Дима, Руслан, вариант шёпотом |
| [xVibePocketTTS](https://huggingface.co/genvoice/xVibePocketTTS) | Три готовых голоса |
| [Kitten TTS 2 Mini](https://huggingface.co/KittenML/kitten-tts-2-mini) | Анастасия, Наташа, Дмитрий, Иван |
| [Mat TTS V3](https://huggingface.co/matreek/mat-tts-v3) | Женский и мужской, вариант с радостной интонацией |
| [Dialogs-RU](https://huggingface.co/frappuccino/dialogs-ru-vits2) | Маша, Света, Дима, варианты с эмоциями и шёпотом |
| [F5 Russian Emotional](https://huggingface.co/Andreevai/f5-tts-russian-emotional) | Синтетический образец Баи из Silero и [Vocos](https://huggingface.co/charactr/vocos-mel-24khz) |

Для F5 и Mat V3 на процессоре возможна заметная задержка. При переключении загружается только один дополнительный движок. Silero остаётся доступной. Модели работают с фиксированными вариантами голосов. Импорт записей и клонирование через интерфейс не предусмотрены.

#### Установка дополнительных моделей из исходников

После базовой установки нужны Git, uv, curl.exe и доступ к источникам моделей. Учитывайте лицензии каждой модели. Скрипт получает код и веса из закреплённых ревизий, сверяет контрольные суммы и сохраняет их в speech-models. Пакеты для двух семейств движков устанавливаются в отдельные окружения Python. Выполните из корня репозитория в PowerShell

```powershell
$d = "$env:LOCALAPPDATA\VersaillesBasalt"
$p = "$d\speech-ru\Scripts\python.exe"
$q = "$d\voices7\Scripts\python.exe"
$l = "$d\voices-onnx\Scripts\python.exe"
uv venv --python $p "$d\voices7"
uv venv --python $p "$d\voices-onnx"
uv pip install --python $l "git+https://github.com/maxmelichov/BlueTTS.git@ab6af96b47c594729ff289fb0021530bc0747591" kittenml==0.9.9 scipy
uv pip install --python $q --index-url https://download.pytorch.org/whl/cpu torch==2.11.0+cpu torchaudio==2.11.0+cpu
uv pip install --python $q "git+https://github.com/GenVoice/xVibePocketTTS.git@b3af79b3fa0dec69436b7cdccf6421172f4adec0" numpy==2.2.6 scipy soundfile safetensors librosa vocos==0.1.0 pymorphy3 torchdiffeq x-transformers==2.35.31 einops einx jieba pypinyin "setuptools<81" rjieba wandb accelerate ema-pytorch datasets==3.6.0
uv pip install --python $q --no-deps f5-tts==1.2.1
& $p -B -X utf8 tools\voice_models.py
& $p -B -X utf8 tools\voice_catalog.py
& $p -B -X utf8 tools\check_voices.py
Copy-Item tools\voice_catalog.py,tools\voice_worker.py,tools\versailles_voice.py -Destination $d
```

Последняя проверка использует отдельную тестовую фразу. Каждая из семи моделей обрабатывает её через локальный HTTP-сервер. Примеры сохраняются в папке preview. Запускайте приложение через обновлённый скрипт озвучки. Для возврата к базовым голосам выберите Silero 5.5.

## Проверка распознавания

После установки из корня репозитория выполните

```powershell
$env:VERSAILLES_TINY_FOLDER="$env:LOCALAPPDATA\VersaillesBasalt\app-ru"
$env:VERSAILLES_FIXTURES="$env:TEMP\VersaillesSileroBench"
& "$env:LOCALAPPDATA\VersaillesBasalt\speech-ru\Scripts\python.exe" -B tools\voice_fixtures.py
.\scripts\build-windows.cmd test --build-system native --filter BasaltHandsFreeTests
```

Проверка сверяет действия на десяти синтетических фразах без выполнения на компьютере. Время распознавания измеряется после выделения фразы и не включает ожидание тишины (около 320 мс), ответ Qwen и озвучку. Для сборки приложения после тестов повторите команду с параметром `/SUBSYSTEM:WINDOWS`.

## Ограничения

В режиме Basalt интерфейс и голосовые ответы используют русский язык. Названия моделей и приложений сохранены. В сообщениях сторонних программ и редких ошибках может встречаться английский текст. В режиме --hands-free распознавание имени выполняется после окончания фразы. Короткие команды запуска известных приложений переводятся в формат встроенных правил. Для других команд используется обычная обработка Versailles. Распознавание и ответ модели сами по себе не гарантируют выполнения команды. Перед работой с важными данными проверьте выбор окна на безопасной задаче. Модели для принятия решений и генерации ограничены локальным адресом. Это не блокировка всей сети для приложения.
