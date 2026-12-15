# Protocol implementation attribution

`Sources/SwiftEdgeTTS/EdgeSignature.swift` is a Swift adaptation of the GEC v2 protocol digest in [rany2/edge-tts](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/drm.py), copyright (c) 2025– rany <rany@riseup.net>, licensed under LGPL-3.0. The modified Swift implementation is distributed under the same license; see [LICENSES/edge-tts-LGPLv3.txt](LICENSES/edge-tts-LGPLv3.txt). The remaining original project code retains its MIT license.

No Python package or external runtime dependency is included. Redistributing a combined binary requires complying with the applicable LGPL terms, including the user's ability to modify/relink the LGPL portion; this is especially relevant to static linking. The source for the adaptation is included in this repository.
