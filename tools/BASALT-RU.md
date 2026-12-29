# Versailles Basalt для Windows

Экспериментальный режим запуска с параметром `--basalt-local`. Обычная сборка без параметра сохраняет прежнее поведение. Используются общие настройки и сохранённый в диспетчере учётных данных Windows ключ. Одновременно запускайте только одну версию.

1. Включите Vision в Basalt Studio и запустите API для одной модели Qwen4.
2. Во вкладке Text сохраните OpenAI Compatible с адресом `http://127.0.0.1:8080/v1`, моделью `basalt` и текущим ключом из Monitor. При смене ключа обновите его здесь же.
3. Выберите локальное распознавание речи. Отключите Silent mode для озвучки. Режим простых команд Use Local-Only Mode отключает и Qwen4.
4. После запуска сборки переходите к настройке клавиш. Зажмите выбранную комбинацию, произнесите команду и отпустите.

## Сборка

Нужны Windows x64, Visual Studio Build Tools 2022 с C++, Windows SDK и Swift 6.4.4. Из корня репозитория выполните в PowerShell

```powershell
.\scripts\build-windows.cmd build --build-system native -c debug --product VersaillesWinApp -j 12 -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
.\scripts\build-windows.cmd test --build-system native --filter BasaltDecisionProviderTests
```

Для отдельного запуска создайте папку с такой структурой

- `app/VersaillesBasalt.exe` — копия `.build/x86_64-unknown-windows-msvc/debug/VersaillesWinApp.exe`. Рядом разместите DLL из Swift Runtimes/usr/bin, AppIcon.ico, LICENSE, NOTICE и Resources/NameSound/versailles.f16.
- `voice/` — изолированное окружение Python 3.12 с пакетом supertonic==1.3.1. Это дополнительный компонент для озвучки, Swift-пакет от него не зависит.
- `model/` — каталоги onnx и voice_styles, config.json и LICENSE из [Supertonic 3](https://huggingface.co/Supertone/supertonic-3/tree/3cadd1ee6394adea1bd021217a0e650ede09a323). Веса не входят в репозиторий.
- Скопируйте сюда же tools/versailles_voice.py и tools/basalt_probe.py.

Проверка без управления экраном — `voice\Scripts\python.exe versailles_voice.py --check`. Команда передаёт локальной модели вымышленную русскую фразу и тестовый прямоугольник, проверяет ответ и получение звука. Нулевой код означает успех.

Запуск без терминала — `voice\Scripts\pythonw.exe versailles_voice.py`. Служба синтеза слушает случайный порт на 127.0.0.1 и завершается вместе с приложением.

## Ограничения

Интерфейс переведён частично. Голосовой вызов по имени и встроенные правила простых команд наследуются от оригинала. Распознавание и ответ модели сами по себе не гарантируют выполнения команды. Перед работой с важными данными проверьте выбор окна на безопасной задаче. Модели для принятия решений и генерации ограничены локальным адресом. Это не блокировка всей сети для приложения.
