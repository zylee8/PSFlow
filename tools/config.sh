# Shared build flags for native code and integration tests.
CFLAGS=(-fobjc-arc -fmodules -fblocks -arch arm64 -mmacosx-version-min=15.5 -O2 -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations -Ivendor/arm64/include -Isrc)
LIBS=(vendor/arm64/{libChiakiCore,libopus,libjson-c,libminiupnpc,libevent,libcrypto}.a -framework AppKit -framework WebKit -framework Security -framework Metal -framework MetalFX -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework CoreGraphics -framework QuartzCore -framework CoreServices -framework GameController -framework AudioToolbox -framework Accelerate -lcurl -lz)
LIBS+=(-framework AVFoundation -framework CoreMediaIO -framework IOKit)

