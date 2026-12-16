# SMB-Vanilla — 32-bit iOS 6 Theos Port

A native iOS port of *Super Mario Bros.* and *Super Mario Bros.: The Lost Levels*, based on [nukep/SMB-Vanilla](https://github.com/nukep/SMB-Vanilla).

This project targets legacy 32-bit iOS devices running iOS 5+, using Theos and the iOS 6.1 SDK.

## Supported Build Configuration

| Component | Configuration |
|---|---|
| Build system | Theos |
| SDK | **iPhoneOS 6.1 SDK** |
| Minimum deployment target | iOS 5.0 |
| Architectures | armv7, armv7s |
| Compiler | Clang / LLVM |
| Objective-C | ARC |
| C++ | C++11 / libc++ |
| Package format | Debian (.deb) |

**Important:** iOS 6.1 SDK is currently the only tested and supported SDK. Newer SDKs (iOS 7.1, 9.3, 10.3, etc.) may work with adjustments but are not officially supported yet.

## Supported Devices

The build targets 32-bit ARM architectures:

- **armv7:** iPhone 3GS, iPhone 4, iPhone 4S, iPod touch 4G, iPad 1/2/3, iPad mini 1.
- **armv7s:** iPhone 5, iPad 4.

Actual device support also depends on whether the device can run iOS 5+.

## Requirements

- Linux host
- Git
- Existing Theos installation
- iPhoneOS6.1.sdk installed in `$THEOS/sdks/`
- 32-bit ARM iOS toolchain
- SSH access to the target device (optional, for direct installation)

The build scripts automatically detect Theos in:

- `$THEOS`
- `~/theos`
- `/opt/theos`
- `/usr/local/theos`

## Building

### 1. Clone this repository

```bash
git clone https://github.com/farid1991/smb-vanilla-ios6.git
cd smb-vanilla-ios6
```

### 2. Build
```bash
chmod +x build_all.sh scripts/setup_smbvanilla.sh
./build_all.sh
```

The script handles:
- Checking build tools and Theos.
- Checking the iOS 6.1 SDK.
- Downloading upstream SMB-Vanilla sources.
- Initializing required Git submodules.
- Applying iOS 6 compatibility patches.
- Applying local project fixes.
- Building the application.

### 3. Manual build
Alternatively, run the upstream setup separately:
```bash
./scripts/setup_smbvanilla.sh
make package FINALPACKAGE=1
```
To install directly on a connected device over SSH:
```bash
make package install FINALPACKAGE=1 THEOS_DEVICE_IP=192.168.1.x
```

The generated Debian package is placed in packages/.


## SDK Compatibility
The current Makefile uses:
```
ARCHS = armv7 armv7s
TARGET = iphone:clang:6.1:5.0
IPHONEOS_DEPLOYMENT_TARGET = 5.0
```

The iOS 6.1 SDK is the reference build environment.

Although newer SDKs may retain 32-bit ARM support, they can introduce differences in framework availability, compiler behavior, linking and runtime compatibility.

Experimental newer SDK builds may require Makefile adjustments and additional testing on actual iOS 6 devices.


## Installing ROMs
Copy your legally obtained ROM files into the application's Documents directory:
- `Super Mario Bros.` — `.nes`
- `Super Mario Bros. 2 (Japan)` — `.fds`

The application is installed under /Applications, so iTunes File Sharing is not available by default.

You can transfer ROMs using:
- `Filza / iFile`
- `SSH / SCP`
- `Safari or Mail using Open In... SMB Vanilla`

The Documents directory is located under:
```
/var/mobile/Documents/
```


## Upstream Projects
This project downloads its upstream dependencies during setup:
- [SMB-Vanilla](https://github.com/nukep/SMB-Vanilla).
- [Nes_Snd_Emu](https://github.com/jamesathey/Nes_Snd_Emu)
- [emu2413](https://github.com/digital-sound-antiques/emu2413)

Their source code is not included directly in this repository. The setup script retrieves the required repositories and Git submodules.

Please refer to the respective upstream repositories for their licensing terms.


## AI Assistance Disclaimer

This project was developed with assistance from AI tools, including:

- ChatGPT by OpenAI
- Claude by Anthropic

AI tools were used to assist with code development, debugging, compatibility fixes, build configuration, and documentation.

All generated or suggested changes are subject to human review, testing, and verification. AI assistance does not imply endorsement by OpenAI or Anthropic.


## License
See the upstream projects and their respective licenses for source-code licensing information.
