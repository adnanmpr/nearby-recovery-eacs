CC := xcrun clang
CFLAGS := -fobjc-arc -fblocks -Wall -Wextra -Werror
TOOLS := nearby_probe nearby_basicconfig nearby_eacs
BINS := $(addprefix build/,$(TOOLS))

.PHONY: all check clean
all: $(BINS)

build:
	mkdir -p build

build/nearby_probe: src/nearby_probe.m resources/nearby_probe.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -framework CoreBluetooth -Wl,-sectcreate,__TEXT,__info_plist,resources/nearby_probe.Info.plist $< -o $@

build/nearby_basicconfig: src/nearby_basicconfig.m resources/nearby_basicconfig.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -Wl,-sectcreate,__TEXT,__info_plist,resources/nearby_basicconfig.Info.plist $< -o $@

build/nearby_eacs: src/nearby_eacs.m resources/nearby_eacs.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -Wl,-sectcreate,__TEXT,__info_plist,resources/nearby_eacs.Info.plist $< -o $@

# Offline checks only: no scan, connection, pairing, or erase.
check: all
	./build/nearby_probe --check
	./build/nearby_probe --test-parser
	./build/nearby_basicconfig --check
	./build/nearby_eacs --check
	./build/nearby_eacs --selftest

clean:
	rm -rf build
