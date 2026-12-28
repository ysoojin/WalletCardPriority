# WalletCardPriority

iOS 17.0 / Dopamine RootHide용 Wallet 트윅입니다. Aemulo 등으로 이미 등록한 일반 패스를 측면 버튼 두 번 클릭 시 우선 표시합니다. 기존 지갑 앱과 Apple Pay 기본 결제 설정은 그대로 둡니다.

## 상태

- iOS 17.0 / Dopamine RootHide 실기기에서 v0.1.5의 사원증 우선 표시 및 선택 동작을 사용자가 확인했습니다. v1.0.0은 같은 트윅 코드의 정식 배포 버전입니다. 실제 NFC 출입 리더기와 Apple Pay 결제의 전체 회귀 검증은 별도로 필요합니다.
- `Passbook`(지갑 앱)에서 패스를 선택하고, `SpringBoard`에서는 측면 버튼 두 번 누름을 관찰하며, `PassbookUIService`에서는 해당 사용자 버튼에 의한 초기 카드 표시만 대상으로 합니다.
- 설정이 꺼져 있거나 지정한 유효한 일반 패스를 찾을 수 없으면 기본 동작으로 돌아갑니다.
- 회사에서 사용을 허용한 본인 패스만 선택하세요. NFC 복제, 인증 우회, 결제 승인 변경은 구현하지 않습니다. Aemulo 자체의 사용 가능 여부는 별개입니다.

## 다운로드

[GitHub Releases](https://github.com/ysoojin/WalletCardPriority/releases/latest)에서 RootHide용 `.deb`를 다운로드해 주세요. 신규 정식 버전은 자동 빌드가 성공한 뒤 공개됩니다.

## 설정

1. RootHide용 DEB를 Sileo로 설치합니다. PreferenceLoader가 필요합니다.
2. 지갑 앱을 직접 실행하고 화면 하단의 **우선 패스 선택** 버튼에서 원하는 일반 패스를 선택합니다. 카드 자체를 길게 누를 필요가 없습니다.
3. 설정 → WalletCardPriority에서 선택된 패스 이름을 확인하고 사용을 켭니다.
4. 설정 맨 아래 리스프링을 필요 시 눌러 확인합니다. 측면 버튼을 두 번 클릭해 테스트합니다.
5. 다른 결제 카드도 정상적으로 선택되는지 확인합니다. 문제가 있다면 사용을 끄거나 Sileo에서 제거하세요.

패스 고유 ID는 RootHide의 jailbreak-private 공유 데이터 경로에만 저장되며 로그에 기록되지 않습니다. 0.1.3부터 기존 앱별 CFPreferences 대신 RootHide 공유 파일을 사용하므로 업데이트 후 패스를 다시 지정하고 사용을 켜야 합니다. 설정의 저장 상태와 팝업 동작 필드(상태 새로고침)를 통해 값 저장, 팝업 훅 로드, 패스 조회 여부를 점검할 수 있습니다. 0.1.4부터 팝업의 초기 표시 메서드와 컨텍스트 기반 컨트롤러/카드 스택 표시 경로를 검사합니다. 버튼 요청이며 리더기 감지 중 또는 결제 후가 아닌 경우에만 기존 일반 패스 ID를 최초 한 번 선택합니다. 원래 인증·표시 컨텍스트와 완료 핸들러는 변경하지 않습니다. 상태의 '컨텍스트 아님' 또는 '팝업 표시 진입'은 추가 호출 경로 확인에 도움이 됩니다. 0.1.5부터 SpringBoard의 실제 측면 버튼 이중 누름 동작을 관찰하고, 6초 이내의 일회성 신호와 원래 비접촉 리더기/결제 후가 아닌 컨텍스트가 함께 확인될 때만 최초 카드 표시를 변경합니다. 버튼 이벤트 자체, 인증, 결제 설정은 그대로 유지됩니다. 업데이트 후 리스프링하고 설정의 '측면 버튼 감지'와 '팝업 동작'을 확인하세요. 표시 요청은 표시 성공을 보장하지 않습니다. 선택 해제로 저장된 패스를 제거할 수 있습니다. 이전 버전에서 이름을 입력했다면 새 버전에서 지갑을 통해 다시 선택하세요. RootHide의 대상 앱 트윅 주입과 환경의 설정 접근이 허용되어야 합니다. 패스 지정 및 우선 표시는 사용자 실기기에서 확인되었습니다. 리스프링과 전체 기능의 독립 검증은 별도로 필요합니다. 버튼 자체가 보이지 않으면 지갑 앱을 완전히 종료 후 다시 실행하고 RootHide에서 지갑 앱의 트윅 로드 상태를 확인하세요. 버튼이 보이지만 일반 패스 없음이 나오면 패스 조회 경로 검증이 필요합니다.

## 빌드

RootHide의 Theos를 설치하고 iOS SDK 및 ldid가 설치된 환경에서:

```sh
export THEOS="$HOME/theos"
make clean
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
```

산출물: `packages/*.deb`. 일반 rootless와 RootHide는 서로 다른 패키지이며 이 프로젝트는 RootHide를 기본 대상으로 설정했습니다.

GitHub Actions에서 수동 빌드를 실행할 수 있습니다. 빌드 산출물은 실행 결과의 Artifacts에 저장되며, main 브랜치의 정식 버전은 검증된 DEB와 SHA-256 체크섬을 GitHub Releases에 자동 공개합니다. 이미 발행된 버전은 덮어쓰지 않습니다.

## 기기 검증 사항

- 사용 OFF 및 패스 미선택: 원래 Wallet 동작.
- 정확히 일치하는 유효한 일반 패스: 해당 패스 우선 표시 여부.
- 다른 카드 선택 및 일반 Apple Pay 사용: 정상 작동 여부.
- 잠금 상태와 잠금 해제 상태 각각 확인.
- 삭제/만료된 패스: 원래 카드 표시.
- 트윅 비활성화 또는 제거 후 원래 동작 복원.

이 버전은 비공개 PassKitUI API를 이용하는 첫 정식 배포입니다. 확인된 기능 외에는 검증 범위를 확대하지 않았습니다. iOS 17.0의 실제 호출 경로 또는 Aemulo 호환성이 다르면 우선 표시가 되지 않을 수 있습니다. 빌드 성공은 기기 동작 검증을 의미하지 않습니다.

## 참고

- [iOS 17 Runtime Headers — PKPassGroupsViewController](https://github.com/MTACS/iOS-17-Runtime-Headers/blob/main/PrivateFrameworks/PassKitUI.framework/PKPassGroupsViewController.h)
- [RootHide developer guide](https://github.com/roothide/Developer)
