#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
jdk=tools/touch-sdk/jdk/Contents/Home/bin
out=build/lan/offline
mkdir -p "$out"
"$jdk/javac" --release 11 -d "$out" src/tablet/LanProtocol.java src/tests/Wireless/AndroidLanTests.java
"$jdk/java" -cp "$out" local.padside.touch.AndroidLanTests
# Exercise the real USB packet parser without device I/O, key generation or preference updates.
sed -n '/struct LANPeer:/,/^    static func pair(/p' src/Wireless/LANPeer.swift | sed '/^    static func pair(/d;/^    func sign(/,$d' > "$out/packet.txt"
{ echo 'import Foundation'; sed -n '/^enum PairError:/,/^}/p' src/Wireless/LANPeer.swift; cat "$out/packet.txt"; echo '}'; cat src/tests/Wireless/PeerTests.swift; } > "$out/main.swift"
swiftc -swift-version 5 "$out/main.swift" -o "$out/packet"
"$out/packet"
zsh src/tests/Wireless/ClientCheck.sh
host=src/host/Sources/MacExtend
{ cat "$host/Server.swift"; echo; cat src/tests/Wireless/TransportTests.swift; } > "$out/ServerTest.swift"
swiftc -swift-version 5 -parse-as-library "$host"/{Config,Log,Protocol,StreamStats}.swift "$out/ServerTest.swift" -o "$out/transport"
"$out/transport" | tail -1
if [[ ${MORK_OFFLINE:-0} == 1 ]];then
    swiftc -swift-version 5 -D OFFLINE_POLICY -parse-as-library "$host"/{Config,Protocol}.swift src/tests/Wireless/RateTests.swift -o "$out/tiers"
else
    { cat "$host/Encoder.swift"; echo; cat src/tests/Wireless/RateTests.swift; } > "$out/EncoderTest.swift"
    swiftc -swift-version 5 -parse-as-library "$host"/{Config,Log,Protocol}.swift "$out/EncoderTest.swift" -o "$out/tiers"
fi
"$out/tiers" | grep '^PASS '
zsh src/tests/Wireless/MirrorCheck.sh
