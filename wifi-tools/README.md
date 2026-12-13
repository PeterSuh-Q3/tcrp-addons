# Optional WPA2 Personal Wi-Fi

Run `bash tools/configure-wifi.sh user_config.json` in tinycore-redpill.
The terminal prompts for SSID and a hidden password. An empty SSID disables
Wi-Fi. Install the wifi-tools addon and rebuild the loader after changes.
No menu changes are required.

The paired functions files stage /addons/mshell-wifi.conf with mode 0600.
The passphrase is converted to a derived PSK. That key is still a credential:
neither user_config.json nor the initrd should be published or shared.

The wifi-tools addon starts an asynchronous worker at rcExit. It waits up to 300 seconds for
a wireless interface, starts WPA2 authentication, and normally leaves DHCP to
the existing network manager. If authentication succeeds but no address or
network manager is present, it starts udhcpc; an existing default route on a
different interface prevents this fallback to protect wired connectivity.
It does not load drivers or firmware. Those must already be
present and compatible. WPA3-only, enterprise authentication and open networks
are not supported by this configuration interface.

The bundled `wpa_cli` checks for WPA authentication completion before the
worker reports success. Supplicant output is captured without the unsupported
`-f` option. Before starting its DHCP fallback, the worker conservatively checks
for existing DHCP clients or network managers and does not intentionally start
a competing client. A simultaneous external start cannot be ruled out.

For DSM 7, the late event also stages a boot service that reconnects Wi-Fi
after the transition to DSM and requests DHCP through `synonet` after WPA
authentication. The derived PSK is stored in a root-only configuration file;
it is not placed in a kernel command line or service command. This DSM-stage
flow requires validation on the target hardware and has not been enabled for
DSM 6. See `THIRD-PARTY-NOTICES.md` for the RR wireless attribution.
An existing IPv4 address, network manager, or default route on another
interface is preserved; in these cases this service does not request DHCP.

At `rcExit`, the worker now records an early snapshot even if no Wi-Fi config
is present, then records a final snapshot after the connection attempt. It
waits up to five minutes for a non-link-local IPv4 address. Each snapshot is
saved under `wifi-diagnostics/<timestamp>/{early,final}/` on loader P3 and, if
present, also on the FAT/VFAT SD volume labeled `WIFILOG`. P3 is found using
filesystem UUID `6234-C863` or `8765-4321`; the SD fallback uses its volume
label. Captures include `dmesg`, available `/var/log/lrc` files, relevant
system-log lines, interface/route/module/process state, and the WPA
supplicant log when present. The configuration file is never copied, and
password-like values in collected text logs are redacted. `/var/log/lrc` files
larger than 16 MiB are listed but not copied. If neither destination is
available, the failure is sent to the system logger and snapshots remain only
in volatile `/run`.

On an epyc7002 DSM 7.4.1 junior pilot, the addon was copied manually and its
mktemp-free startup path connected a BCM43602 device using separately staged
pilot drivers and firmware. WPA2 authentication, DHCP and gateway reachability
were verified. This is not an end-to-end rebuilt-loader or cross-platform test.

wifi-tools.tgz contains an isolated Alpine 3.20 x86-64 musl runtime; it does
not overwrite DSM libraries. Rebuild with `sh wifi-tools/build-wifi-tools.sh` from
the repository root, or run the manual `Build Wi-Fi tools` workflow.
The workflow always uploads a test artifact; its `publish` option also commits
the archive and updates the recipe hash. PACKAGES and PACKAGE-INFO record
installed package metadata, not complete source or license documentation.
Third-party license texts and package-version notices are included; see
`THIRD-PARTY-NOTICES.md`. The separately generated `wifi-tools-sources.tgz`
contains matching upstream source archives and Alpine patches, verified using
the SHA-512 checksums from each exact Alpine recipe. Run
`sh wifi-tools/build-sources.sh` to generate it. Publish the source archive
alongside the binary archive; it is not downloaded during normal addon setup.

## 한국어

DSM 7에서는 `late` 이벤트가 부팅 서비스를 설치해 DSM 진입 후 Wi-Fi를
재인증하고 인증 성공 시 `synonet`으로 DHCP를 요청합니다. 접속용 파생 PSK는
root 전용 파일에 저장하며 커널 명령줄이나 서비스 명령에 넣지 않습니다.
기존 IP·DHCP 관리자 또는 다른 인터페이스의 기본 경로가 있으면 이를 유지하며
서비스가 DHCP를 새로 요청하지 않습니다.
DSM 6에는 이 서비스를 적용하지 않습니다. DSM 단계의 실기 검증은 별도로 필요합니다.

메뉴 대신 위 설정 스크립트에서 SSID와 비밀번호를 입력한 뒤 로더를
재빌드합니다. wifi-tools addon은 주니어에서 WPA 인증 후 기존 DHCP 관리자를
기다립니다. IP와 관리자가 모두 없을 때만 `udhcpc`를 실행하며, 다른 인터페이스의
기본 경로가 있으면 유선 연결 보호를 위해 실행하지 않습니다. 무선 드라이버와
펌웨어는 별도로 준비되어 있어야 합니다.
설정 파일과 initrd에는 접속 가능한 자격정보가 있으므로 공개하지 마세요.
`rcExit`에서 Wi-Fi 설정 유무와 관계없이 초기 진단을 저장하고, 연결 시도 후
최종 진단도 저장합니다. 최대 5분 동안 링크 로컬이 아닌 IPv4 주소를 기다립니다.
각 진단은 P3와, 발견되면 `WIFILOG` 라벨의 FAT/VFAT SD 볼륨 양쪽에
`wifi-diagnostics/<시간>/early/`, `final/` 경로로 기록합니다. P3는 UUID
`6234-C863` 또는 `8765-4321`로 찾습니다. 로그에는 `dmesg`, `/var/log/lrc`, 관련
시스템 로그, 네트워크/모듈/프로세스 상태와 WPA 로그가 들어갑니다. Wi-Fi 설정은
복사하지 않고, 수집 텍스트의 비밀번호 유사 항목은 마스킹합니다. `/var/log/lrc`의
16 MiB 초과 파일은 복사하지 않고 목록에 기록합니다. 두 저장소 모두 사용할 수
없으면 시스템 로그에 사유를 남기며 진단 자료는 휘발성 `/run`에만 남습니다.
epyc7002 DSM 7.4.1 주니어에 수동 복사하고 별도 준비한 BCM43602 드라이버와
펌웨어를 사용해 WPA2 연결·DHCP·게이트웨이 통신을 확인했습니다. 로더
재빌드부터의 전체 흐름과 다른 플랫폼은 아직 검증하지 않았습니다.
소스 묶음은 바이너리와
함께 별도로 공개해야 하며, 일반 addon 설치 시 내려받지 않습니다.
