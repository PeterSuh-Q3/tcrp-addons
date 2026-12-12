This Addon is not included in bundled-exts.json.

## NVMe system startup stability

To reduce boot failures when an NVMe system partition node is recreated during disk inspection, the addon waits for the node's device number to stabilize before system RAID assembly. The wait is installed only when the Synology assembler and disk-discovery scripts match the expected layout. A pattern-based NULL-pointer guard is applied to scemd only when its executable structure and candidate padding pass the guard's checks; unsupported layouts retain the existing behavior. Indirect references to padding cannot be ruled out by static inspection alone. Five consecutive DSM boots were confirmed on one SA6400 with the earlier test configuration; this production integration still requires physical boot validation.

## NVMe 시스템 부팅 안정성

디스크 검사 중 NVMe 시스템 파티션 장치가 재생성되면서 부팅에 실패할 가능성을 줄이기 위해, 시스템 RAID 조립 전에 장치 번호가 안정될 때까지 기다립니다. 이 대기는 시놀로지의 조립·디스크 탐색 스크립트가 예상한 구조와 일치할 때만 설치됩니다. 또한 `scemd`의 실행 구조와 코드 공간 검사에 통과한 경우에만 패턴 기반 NULL 포인터 방어를 적용하며, 조건이 맞지 않으면 기존 동작을 유지합니다. 정적 검사만으로 코드 공간에 대한 간접 참조를 완전히 배제할 수는 없습니다. 기존 시험 구성으로 SA6400 실기에서 5회 연속 DSM 정상 부팅을 확인했으며, 이번 정식판 구성의 실기 부팅 검증은 별도로 필요합니다.
