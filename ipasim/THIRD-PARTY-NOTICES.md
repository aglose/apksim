# Third-party notices (ipasim)

ipasim is licensed under the Apache License 2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). Its macOS runners and
experimental Linux arm64 runner build on, fetch, or redistribute the third-party components below under their own
licenses. This is a good-faith summary, not legal advice.

| Component | Used for | License |
|---|---|---|
| [QuickJS-ng](https://github.com/quickjs-ng/quickjs) 0.19.0 (`experimental/ios-linux-macho/javascriptcore/fetch.py`; in the Linux iOS runner's `JavaScriptCore.dylib`) | JavaScript engine under JavaScriptCore | MIT (`LICENSE.quickjs-ng.txt` beside the runner in the image) |
| [LLVM libc++](https://libcxx.llvm.org/) | C++ runtime in the Linux iOS runner (`libc++.1.dylib`) | Apache 2.0 with LLVM Exception (`LICENSE.libc++.txt` in the image) |
| [Swift](https://github.com/swiftlang/swift), [swift-foundation](https://github.com/apple/swift-foundation), [swift-foundation-icu](https://github.com/apple/swift-foundation-icu), and [swift-collections](https://github.com/apple/swift-collections) | Swift standard library and Foundation overlays in the Linux iOS runner | Apache 2.0 with Runtime Library Exception / Unicode License (license and notice files beside the runner in the image) |
| [dotnet/macios](https://github.com/dotnet/macios) (commit `0ce48694987fcd2d21d3f4562c42b0fe988b29cd`; AudioToolbox and AVFAudio numeric constants in `experimental/ios-linux-macho/sdk/include/AudioToolbox/`) | Numeric constants for audio file and converter APIs | MIT |
| [SimSlim](https://github.com/MobAI-App/simslim) (names of services compared with its list, and where the simulator keeps its overrides; `native/ios/coresim/sim_diet.c`) | CoreSimulator diet profile service list | MIT; notice below |

## SimSlim

```
MIT License

Copyright (c) 2026 Interlap

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

`native/ios/coresim/sim_diet.c` has a list of its own, made from what the simulator loads, and no code of SimSlim. Its
list and notes helped to choose: most names are in both.
