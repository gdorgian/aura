# llama.cpp

`Tools/bootstrap-nomic.sh` downloads `llama.xcframework` from llama.cpp release `b9623` into this folder, checks its
checksum, and keeps only the iOS device and simulator parts. `Tools/setup.sh` runs it for you. Git ignores the framework.

Use `Tools/bootstrap-nomic.sh --check` to check an existing copy without network access.

The app downloads its on-device log reader itself, when the wearer asks for it. That model is FunctionGemma, retrained
and modified by the Aura project. `Resources/Gemma-NOTICE.txt` is the notice the Gemma Terms of Use require with it.
