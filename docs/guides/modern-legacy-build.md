# Modern Mac legacy camera builds (experimental)

Build the existing Objective-C Xcode targets on Apple Silicon using the
OpenRevive-pinned Theos and cctools toolchain. This workflow creates developer
IPAs for jailbroken test devices with AppSync Unified.

```sh
make bootstrap
make doctor
make build TARGET=legacy
make build TARGET=classic
```

The installation and build output is local to `build/modern-legacy/`. Bootstrap
installs GNU Make and ldid with Homebrew, and downloads a pinned Theos, cctools
1030.6.3 / ld64 956.6, and archived SDKs. It requires network access on the first
run. The SDK archives from the historical mirror are verified by SHA-256. The
toolchain takes approximately 1.4 GB on this Mac.

The build reads the Release settings, source phases, framework phases and
resource phases from the original Xcode project for each invocation. The script
creates the two Theos Makefiles and stages the selected localized resources,
icons, launch images and Info.plist in the build directory.

| Target | Minimum OS | Architectures | IPA |
| --- | --- | --- | --- |
| `legacy` | 6.0 | armv7 | `build/modern-legacy/legacy/RetroLiveCamera.ipa` |
| `classic` | 7.0 | armv7, arm64 | `build/modern-legacy/classic/RetroLiveClassic.ipa` |

The original project was built using Xcode 6.2 with SDK 8.2. If that SDK is
available, place it or a symlink to it in `build/modern-legacy/theos/sdks/iPhoneOS8.2.sdk`.
Otherwise bootstrap provides SDK 8.1. `SDK_VERSION=8.1 make build TARGET=legacy`
selects the tested SDK explicitly. An existing external Theos installation can
be selected by setting `THEOS`.

## Device installation

### Wi-Fi installation

The iPhone must be jailbroken, with Cydia available. Install the following
packages on the phone:

- **OpenSSH**: search for it in Cydia and install it to enable remote access.
- **AppSync Unified**: enables installation of the developer IPA. The original
  source is `https://cydia.akemi.ai/`. If it is unavailable, add the
  [Legacy iOS Kit repository](https://lukezgd.github.io/repo/).
- **appinst (App Installer)**: installs the IPA from the command line. Search
  by name or package identifier (`ai.akemi.appinst`). If the original source
  is unavailable, Olsro's third-party archive at `https://cydia.olsro.fr/personal/`
  lists [appinst 2.1.1](https://cydia.olsro.fr/personal/package/ai.akemi.appinst/index.html)
  for rootful iOS 5 and later.

Add repositories in Cydia using Sources > Edit > Add, then refresh Sources
before searching for packages.

Connect the Mac and iPhone to the same trusted Wi-Fi network. On iOS 6, open
Settings > Wi-Fi, tap the blue arrow beside the connected network, and read
the IP Address field. The following example uses `192.168.1.100`; replace it
with the address shown on your phone.

Legacy OpenSSH may offer only the `ssh-rsa` and `ssh-dss` host key types, which
modern OpenSSH disables by default. Add a host-specific entry to the Mac's
`~/.ssh/config`:

```sshconfig
Host iphone4s 192.168.1.100
    HostName 192.168.1.100
    User root
    HostKeyAlgorithms +ssh-rsa
    PubkeyAcceptedAlgorithms +ssh-rsa
    ControlMaster auto
    ControlPersist 15m
    ControlPath ~/.ssh/retrolive-%C
```

The last three lines enable SSH connection reuse so the deployment script can
run multiple SSH and SCP commands without prompting for the password each
time. Create a separate entry with the appropriate address for each phone.

Connect once to verify the device's host key and test the prerequisites:

```sh
ssh iphone4s 'uname -m; sw_vers -productVersion; command -v appinst'
```

Confirm the host key on the first connection, then enter the device's root
password. The password is not echoed as you type. If the jailbreak still uses
its default root password, change it before continuing with regular Wi-Fi
deployment.

An iPhone 4S running iOS 6.1.3 with appinst installed returns:

```text
iPhone4,1
6.1.3
/usr/bin/appinst
```

With the SSH connection set up, deploy using the device's alias or address:

```sh
make deploy TARGET=legacy DEVICE=iphone4s
make deploy TARGET=classic DEVICE=iphone5c
```

You can also use `DEVICE=root@192.168.1.100` in place of `DEVICE=iphone4s`.
The SSH aliases above are examples. The script uses the original SCP protocol
(`scp -O`) for old SSH servers. It checks the phone model, builds
the target, transfers the IPA to a temporary directory, invokes `appinst`,
compares the installed executable with the IPA, and removes its temporary files.
Bundle identifiers match the Xcode targets so the installer can perform an
in-place update. Verify preservation of settings and photos on a physical
phone before adopting this workflow for regular development.

Common SSH errors during deployment:

- `No route to host`: verify the iPhone's current IP address and that both
  devices share the same network. On the Mac, `nc -G 3 -vz 192.168.1.100 22`
  tests whether the SSH port is reachable. Check OpenSSH on the phone if the
  port is unavailable.
- `no matching host key type found`: make sure the host-specific
  `HostKeyAlgorithms +ssh-rsa` setting above applies to the device.
- `Host key verification failed`: make a normal SSH connection and verify
  the host key before running `make deploy`, which uses strict host key checks.
- `Permission denied` or repeated password prompts: verify the root password.
  The deployment also establishes multiple SSH connections, which can each
  prompt for authentication without connection reuse.
- `connection is not using a post-quantum key exchange algorithm`: this is a
  warning about the legacy SSH server; it does not prevent a connection.

### USB installation

For the USB fallback install `libimobiledevice` and `ideviceinstaller` via
Homebrew, attach a trusted device, and use its identifier from `idevice_id -l`.

```sh
make deploy-usb TARGET=legacy DEVICE=<USB-UDID>
```

Manual launch, camera preview, photo capture, motion capture, library playback,
transfer, and upgrade preservation are still required for device acceptance.
The archived Mac workflow remains available in [Legacy Mac Sync and Build](legacy-mac-sync-build.md).

## Local experiment results (2026-12-23)

Host: native arm64, macOS 27.3.1, Xcode 27.3 / Apple Clang 21.0.0,
GNU Make 4.4.1 and ldid 2.1.5.

- SDK 6.1: ARC with a weak Objective-C property compiled to ARMv7. The real
  Legacy target passed syntax checks for 17 of 24 compilation units. The
  remaining seven reference runtime-guarded APIs introduced in iOS 7, for
  example `masterClock`, `videoZoomFactor`, and camera authorization methods.
- SDK 8.1: both full camera targets compiled and linked with ARC. Their
  executable dependencies are system frameworks and system libraries. All
  29 strongly imported libobjc symbols in Legacy were present in SDK 6.1.
- Legacy: ARMv7, iOS 6.0, SDK 8.1, primary SHA-1 CodeDirectory verified for all
  92 executable code pages. Classic: ARMv7 and ARM64, iOS 7.0, SDK 8.1,
  primary SHA-1 signatures verified for 92 and 104 code pages, respectively.
- Both IPA ZIP archives passed integrity checks, including byte comparison
  of the executable and the staged Xcode target resources.
- A comparison with the same MRC UIKit probe and SDK 6.1 showed that Xcode
  27.3's default linker emits `__picsymbolstub5` and `__nl_symbol_ptr` and
  reports SDK 6.0. Adding the AirBuild3G non-PIE and category-merge flags
  yielded the same layout. Compatible ld64 emitted `__stub_helper` and
  `__la_symbol_ptr` with SDK 6.1, preserving the older lazy-binding layout.
- SSH and USB deployment command sequences were exercised with mocked devices.
  USB tools were installed and `idevice_id -l` returned no attached devices.
- Wi-Fi SSH access was verified on a jailbroken iPhone 4S running iOS 6.1.3.
  Port 22 was reachable, adding `ssh-rsa` to the host-specific configuration
  resolved host key negotiation, and root login confirmed that appinst was
  available at `/usr/bin/appinst`. SSH connection reuse was also verified by
  repeating the device identification command without a password prompt.
- The archived Mavericks workflow was unavailable during this experiment.
  The original SDK 8.2 was unavailable locally. Physical IPA installation,
  launch, camera behavior and data-preserving update remain
  unverified.

## Choice of toolchain

[OpenRevive's Theos experiment](https://openrevive.org/guides/theos-ios6-apple-silicon.html)
validated the compatible native linker on one iPhone 5 running iOS 6.1.4.
[Theos 32-bit deployment](https://theos.dev/docs/32-bit-deployment) documents
why Xcode 27's default linker can produce binaries with incompatible ARM32
binding behavior on old systems.
[AirBuild3G](https://github.com/yellowplushq/AirBuild3G) demonstrates a modern
Clang-based alternative for iOS 4, including generated SDK stubs and Mach-O
patching for ARMv6 and old deployment targets. Its on-device compiler and
agent are geared toward building apps directly on the phone. RetroLive's
minimum systems and ARMv7/ARM64 architectures allow the native compatible
ld64 to link directly against archived SDK libraries. Retain this approach
for the initial device trial.
