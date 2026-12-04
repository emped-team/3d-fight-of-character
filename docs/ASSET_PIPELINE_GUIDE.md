# 외부 고퀄 3D 캐릭터 · Mixamo 모션 리타겟팅 실전 가이드 (`ASSET_PIPELINE_GUIDE`)

본 문서는 외부에서 확보한 고품질 3D 캐릭터 모델(`.glb`, `.fbx`, `.vrm`)과 Mixamo 모캡 클립을 **Blender 5.3 헤드리스 파이프라인**으로 정규화하여 **Godot 4.7 (`Forward+`)** 런타임에 **코드 수정 `0줄`**로 즉시 연결하는 표준 절차를 안내합니다.

> **아트 헌법 핵심 원칙 ([art_auditor_protocol.md](../.agents/rules/art_auditor_protocol.md)):**
> - `Sphere / Cylinder / Cone` 원시 도형 조립 인체·얼굴·머리카락·손가락 및 `PIL.ImageDraw` 2D 그림판 얼굴은 **사전 자동 실격(`EXIT=2`)** 됩니다.
> - 실제 외부 `.glb` 투입 전에는 [character_rig_adapter.gd](../src/rig/character_rig_adapter.gd)가 명시적 기하 전술 마커 모드(`dev_graybox_proxy`)로 동작하며, `assets/characters/<roster_id>/model.glb` 생성 즉시 자동으로 `real_glb` 모드로 전환됩니다.

---

## 1. 무료 고퀄 외부 3D 모델 확보 경로 및 선별 체크리스트

### 1.1 추천 확보처
| 플랫폼 | 적합 용도 | 다운로드 포맷 | 핵심 확인 사항 |
| :--- | :--- | :---: | :--- |
| **Sketchfab** (`Downloadable` 필터) | 스타일라이즈드 무술가 / 외팔·망토 검사 캐릭터, 한손검(`Gryphon` 계열 세이버) | `.glb` / `.fbx` | `Inspector` 탭에서 **Wireframe(얼굴·머리카락 토폴로지)**, **5손가락 본 분리 여부**, `1K~2K` BaseColor 텍스처 유무 확인 |
| **VRoid Hub / VRoid Studio** | 고품질 셀셰이딩 얼굴 법선·테이퍼드 헤어 카드·5손가락 표준 휴머노이드(`J_Bip_*`) | `.vrm` | 클린한 얼굴 SDF/법선과 5손가락 리그가 기본 보장됨 (`blender_normalize_character.py`가 `.vrm` 직접 입력 및 `J_Bip_*` 본 자동 매핑 지원) |
| **The Models Resource** *(내부 R&D / 레퍼런스)* | 상용 격투·액션 게임 급 정밀 비례·스키닝 검증용 테스트 에셋 | `.fbx` / `.dae` | **주의:** 외부 영상 공개·배포 빌드에는 반드시 라이선스 클린 에셋 또는 독자 커스텀 모델만 사용 (IP 안전 분리 엄수) |

### 1.2 다운로드 전 필수 체크리스트 (`5개 항목 모두 충족`)
- [ ] **5손가락 분리 조형 & 본:** 벙어리장갑(Mitten) 구체 손이 아닌 엄지~소지 5손가락 메시 및 본 체인 포함 여부
- [ ] **입체 얼굴 & 테이퍼드 헤어:** 평면 2D 그림판 텍스처가 아닌 3D 안와·코·턱 입체 조형 및 끝단이 뾰족하게 모이는 헤어 카드/스트랜드 여부
- [ ] **의상 두께 & 분리 머티리얼:** 피부(`Skin`), 헤어(`Hair`), 의상/망토(`Cloth`), 금속/무기(`Metal`), 눈(`Eye`) 슬롯 분리 여부
- [ ] **적정 폴리곤 예산 (PC Native):** 캐릭터당 `15,000 ~ 65,000 Tris` 권장 (`1K ~ 2K` 텍스처 유지, 불필요한 WebGL식 저해상도 열화 금지)
- [ ] **기본 포즈:** T-Pose 또는 대칭 A-Pose (어깨·팔꿈치·무릎 초기 뒤틀림 없음)

---

## 2. Mixamo 무료 무술 · 검술 모캡 클립 정확한 검색어 목록

Mixamo(`https://www.mixamo.com`)에서 다운로드 시 반드시 아래 옵션을 통일합니다.
- **기준 스켈레톤 클립 1개 (`idle.fbx`):** `Format: FBX Binary(.fbx)`, `Skin: With Skin`, `Frames per Second: 60`, `Keyframe Reduction: none`
- **나머지 전투/이동 클립:** `Format: FBX Binary(.fbx)`, `Skin: Without Skin`, `Frames per Second: 60`, **`In Place: 체크 필수`** (이동 속도와 런지 물리는 `FighterController`가 권위 제어)

### 2.1 공용 기동 · 방어 · 피격 클립 (`shared_humanoid_combat.glb`)
| 인게임 클립명 (`anim_clip`) | Mixamo 정확한 영문 검색어 | 비고 |
| :--- | :--- | :--- |
| `idle` | `Fighting Idle` 또는 `Martial Arts Idle` | 기본 전투 대기 루프 |
| `walk` | `Crouched Walking` 또는 `Walking` (`In Place`) | 전진/후진 이동 |
| `dash` | `Fast Run` 또는 `Sprint` (`In Place`) | 방향키 더블탭 대시 |
| `jump` / `fall` | `Jumping Up` / `Falling Idle` | `A` 점프 및 체공 |
| `guard` | `Center Block` 또는 `Sword And Shield Block` | `S` 방어 지속 |
| `light_stun` | `Head Hit` 또는 `Medium Hit To Head` | 지상 경직 |
| `knee_drop` | `Stomach Hit` 또는 `Kneeling Down` | 무릎꿇기 스턴 |
| `launch` / `bounce` | `Sweep Fall` / `Flying Back Death` | 공중 띄우기 · 바운드 |
| `knockdown` | `Knocked Out` 또는 `Falling Back Death` | 다운(OTG 피격 가능 상태) |

### 2.2 리신 (`lee_sin` — 맨손 체술 · 발차기) 추천 검색어
| 슬롯 / 기술 | 인게임 역할 | Mixamo 정확한 영문 검색어 |
| :--- | :--- | :--- |
| `D` 지상 콤보 1~3타 | 빠른 정권 → 돌려차기 연계 | `Punching`, `Elbow Punch`, `Roundhouse Kick` |
| `D` 대시 / 공중 공격 | 돌진 플라잉 킥 / 공중 내려차기 | `Flying Kick`, `Jumping Kick` |
| `D` 차지 (가드브레이크) | 정권 모아치기 / 뒤돌려차기 | `Hook Punch` 또는 `Spinning Back Kick` |
| `Q` (`SD`) 음파 / 공명의 일격 | 장풍 발사 → 날아차기 돌진 | `Fireball` (1타 발사), `Flying Knee Punch Combo` (2타 돌진) |
| `W` (`ASD`) 방호 | 순보 회피 기동 + 보호막 | `Dodging Right` 또는 `Quick Roll` |
| `E` (`AD`) 폭풍 | 바닥 내리찍기 충격파 (땅긁 OTG) | `Ground Slam` 또는 `Jump Attack` |
| `R` (`AS`) 용의 분노 | 초강력 회전 발차기 날리기 | `Mma Kick` 또는 `hurricane kick` (`Spin Flip Kick`) |

### 2.3 샹크스 (`shanks` — 한손검 `그리폰` · 패왕색 패기) 추천 검색어
| 슬롯 / 기술 | 인게임 역할 | Mixamo 정확한 영문 검색어 |
| :--- | :--- | :--- |
| `D` 지상 콤보 1~3타 | 한손검 횡베기 → 대각 베기 → 찌르기 | `Great Sword Slash`, `Sword And Shield Slash`, `Sword And Shield Attack` |
| `D` 대시 / 공중 공격 | 발도 돌진 베기 / 공중 종베기 | `Great Sword Run` + `Slash`, `Great Sword Jump Attack` |
| `D` 차지 (가드브레이크) | 양손/한손 모아 내려베기 | `Great Sword High Spin Attack` 또는 `Great Sword Power Up` |
| `Q` (`SD`) 카무사리(신피) | 전방 검기 충격파 발도 베기 | `Sword And Shield Casting` 또는 `Great Sword Slash` |
| `W` (`ASD`) 견문색 패기 | 반격 자세 / 잔상 회피 베기 | `Sword And Shield Parrying` 또는 `Counter Attack` |
| `E` (`AD`) 패왕색 패기 | 전방위 패기 방출 포효 (광역 경직/가드 크러시) | `Standing Taunt Battlecry` 또는 `Roaring` |
| `R` (`AS`) 적발의 일섬 | 초고속 돌진 다단 참격 피니시 | `Great Sword Combo` 또는 `Spinning Sword Slash` |

---

## 3. 디렉터리 구조 및 `assets_raw/` 투입 위치

원본 대용량 다운로드 파일은 Git 및 Godot 임포터에서 자동 제외(`.gitignore` + `.gdignore`)되는 `assets_raw/` 아래에 보관합니다.

```text
3d_fight_of_chractor/
├─ assets_raw/                         # [원본 투입 전용 — Git/Godot 무시]
│  ├─ characters/
│  │  ├─ lee_sin/                      # 리신 원본 (.glb / .fbx / .vrm + 텍스처)
│  │  └─ shanks/                       # 샹크스 원본 (.glb / .fbx / .vrm + 텍스처)
│  └─ animations/                      # Mixamo 원본 .fbx 클립 (idle.fbx, slash_1.fbx ...)
├─ assets/                             # [정규화 완료 런타임 에셋 — Godot 즉시 로드]
│  ├─ characters/
│  │  ├─ lee_sin/
│  │  │  ├─ model.glb                  # 1.75m · Y=0 접지 · +Z 정면 · 7소켓 정규화 GLB
│  │  │  └─ manifest.json              # 정점/삼각형/본/소켓/감사 상태 메타데이터
│  │  └─ shanks/
│  │     ├─ model.glb
│  │     └─ manifest.json
│  └─ animations/
│     └─ shared_humanoid_combat.glb    # SkeletonProfileHumanoid 정규화 공용 모션 팩
└─ tools/                              # Blender 5.3 헤드리스 파이프라인 스크립트 (.gdignore 보호)
```

---

## 4. 1줄 변환 명령어 (Windows PowerShell 5.1)

> PowerShell 5.1 환경이므로 명령어 연결 시 `&&` 대신 `;`를 사용합니다.

### 4.1 캐릭터 모델 1줄 정규화 (`inspect → normalize → manifest 검수` 자동 실행)
```powershell
# 리신 정규화 및 런타임 배치
py tools/import_character.py --roster lee_sin --input assets_raw/characters/lee_sin/source_model.glb ; Write-Host "EXIT=$LASTEXITCODE"

# 샹크스 정규화 및 런타임 배치
py tools/import_character.py --roster shanks --input assets_raw/characters/shanks/source_model.fbx ; Write-Host "EXIT=$LASTEXITCODE"
```

내부적으로 다음 7단계가 자동 수행됩니다:
1. 금지된 원시 도형/2D 얼굴 이름(`Sphere`, `Cylinder`, `Cone`, `pil_face`) 사전 차단(`EXIT=2`)
2. 스켈레톤 좌우 어깨·골반·발끝 벡터 기반 **`+Z` 정면 방향 정렬**
3. 표준 신장 **`1.75m`** 균일 스케일링 및 최하단 발바닥 정점 **`Y = 0.0m` 정밀 접지**
4. `Scale / Rotation` 베이크 적용(음수 스케일 `0%`, 애니메이션 루트 이동 키프레임 자동 비례 보정)
5. Mixamo(`mixamorig:*`) / VRoid(`J_Bip_*`) / Rigify 본 이름을 **Godot `SkeletonProfileHumanoid` 56개 표준 본명**으로 일괄 매핑
6. 정점당 최대 **4본 가중치 제한 및 합 `1.0` 정규화**
7. **7대 표준 소켓 본**(`Hand_R_Weapon`, `Hand_L_Weapon`, `Back_Weapon`, `Foot_R_VFX`, `Foot_L_VFX`, `Chest_VFX`, `Head_Top`) 자동 생성 후 `model.glb` + `manifest.json` 출력

### 4.2 Mixamo 공용 전투 모션 라이브러리 1줄 패킹
```powershell
py tools/import_character.py --pack-animations assets_raw/animations ; Write-Host "EXIT=$LASTEXITCODE"
```
`assets/animations/shared_humanoid_combat.glb`가 생성되며, [character_rig_adapter.gd](../src/rig/character_rig_adapter.gd)가 캐릭터 로드 시 자동으로 `Skeleton3D` 본 트랙을 리타겟팅해 `AnimationTree`(`AnimationNodeStateMachine`)에 연결합니다.

### 4.3 파이프라인 자체 무결성 E2E 셀프 테스트
```powershell
py tools/verify_pipeline.py ; Write-Host "EXIT=$LASTEXITCODE"
```

---

## 5. 독립 `[ART-AUDITOR]` 5앵글 실GPU 검수 흐름 (Zero Self-PASS)

`py tools/import_character.py`가 성공하더라도 `manifest.json`의 초기 상태는 항상 **`AWAITING_ART_AUDIT`**입니다. 제작 워커는 스스로 `PASS`나 `APPROVE`를 선언할 수 없습니다.

1. **실GPU 5앵글 스크린샷 캡처 (저장소 외부 스크래치 경로에 출력, 최소 `1024×1024`):**
   - `front`: 정면 전신 (신장 비례, 어깨·목 라인, 5손가락 분리 식별, 셀셰이딩 색감)
   - `side`: 측면 전신 (코·턱 입체 옆모습, 목 각도, 의상·망토 두께와 드레이프)
   - `back`: 후면 전신 (뒷머리 볼륨·테이퍼링 끝단, `Back_Weapon` 등 소켓 정합)
   - `face_closeup`: 얼굴·목 초근접 (3D 안구·표정 조형, 앞머리 그림자, 외곽선 깔끔함)
   - `in_game_pose`: 실제 인게임 전투 포즈 & 무기 파지 (`Hand_R_Weapon` 5손가락 파지 관통 `0%`, 관절 스키닝 비틀림 `0%`)
2. **전투 모션 연속 프레임 캡처:**
   - `공격 시동(startup) → 접촉 순간(active) → 피격 반응(hitstop/knockback) → 착지/회복(recovery)` 연속 프레임을 측면 + 인게임 카메라로 캡처해 발 미끄러짐과 타격 인과관계를 증명합니다.
3. **독립 `[ART-AUDITOR]` (`gemini-4-carbon-high`) 육안 판정:**
   - 제작 코드를 단 1줄도 수정하지 않은 독립 `[ART-AUDITOR]` 세션이 `read_file`로 5앵글 PNG와 연속 프레임을 직접 열어 검수합니다.
   - 즉시 반려 항목 `0건` 및 전 항목 `8/10` 이상일 때만 최종 **`APPROVE`** 판정이 부여되며, 미달 시 즉시 격리(`REJECT`) 후 보정 재작업을 수행합니다.
