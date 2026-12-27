# Silent Recorder UI

The Flutter interface of Silent Recorder (Windows). It talks to the Rust
engine `sr-engine.exe` over stdin/stdout, one JSON object per line.

- `lib/main.dart`: the single page UI, design tokens and the Persian/English
  strings.
- `lib/engine_client.dart`: starts the engine and sends commands to it.
- `lib/update_checker.dart`: checks GitHub Releases, downloads the setup file
  and starts it with the user's OK.

See the top-level `README.md` for build steps and the rest of the project.
