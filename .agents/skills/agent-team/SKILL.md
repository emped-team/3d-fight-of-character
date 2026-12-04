---
name: agent-team
description: >-
  Multi-agent parallel sprint playbook (Researcher, Gameplay/Combat, 3D Art/Rig,
  Graphics/VFX, UI/Net, QA/Audit). Use whenever executing multi-file sprints to
  enforce strict disjoint file ownership and clean parallel delegation.
---

# Studio Multi-Agent Sprint Playbook

중·대규모 작업을 진행할 때 작업을 전문 스페셜리스트(제작) + 독립 감사관(검수)으로 분할하고, **배타적 파일 소유권(Strict Disjoint File Ownership)**을 엄수해 병렬 워커 충돌을 0%로 유지합니다.

---

## 1. 5-Specialist Sprint Roster + Independent Auditors

| Role | 한국어 역할 | 권장 모델 | 배타적 쓰기 범위 (스프린트 착수 시 경로 확정) | 핵심 책임 |
| :--- | :--- | :--- | :--- | :--- |
| **`researcher`** | 자료조사 · 설계 스펙 팀 | `neon-xhigh` | *(Read-only)* | 레퍼런스 분석, 기술 검증, 코드베이스 조사 및 정확한 인터페이스 계약(Contract) 산출 |
| **`combat-core`** | 전투 · 리깅 · 모션 코어 팀 | `carbon-high` | 전투 로직, 상태머신, 캐릭터 데이터, 리깅/애니메이션 컨트롤러 | 조작감, 콤보/스킬, 히트·피격 물리, 애니메이션 블렌딩 정합 |
| **`art-vfx-gfx`** | 3D 아트 · 셰이더 · VFX 팀 | `carbon-high` *(3D/구조)* / `neon-xhigh` *(셰이더/VFX)* | 3D 에셋 파이프라인, 셰이더, VFX, 스테이지, 카메라 연출 | 고퀄 캐릭터/무기 파이프라인, 스타일라이즈드 셰이딩, 스킬 이펙트·타격감 |
| **`ui-net`** | UI · 로비 · 멀티플레이 팀 | `neon-xhigh` | UI 화면, HUD, 로비/캐릭터 선택, 네트워크 모듈 | 반응형 UI, 전투 HUD, 로비/방 흐름, 온라인 동기화 |
| **`qa-auditor`** | 독립 감사 · QA 검증 팀 | `carbon-high` | *(Read-only 감사 / QA 스크립트 실행)* | 자동 QA `EXIT=0` 확인, 실GPU 5앵글·연속 프레임 육안 검수, 결함·회귀 적발 |

---

## 2. 3-Stage Sprint Pipeline
1. **Stage 1 — Contract & Spec (`#0 총괄디렉터` + `researcher`)**
   - 작업 범위, 모듈 간 인터페이스(함수 시그니처/이벤트/데이터 스키마), 워커별 배타적 파일 소유 목록을 먼저 문서화합니다.
2. **Stage 2 — Parallel Execution**
   - 파일 소유권이 겹치지 않는 워커들을 `ConversationService/CreateConversation` (또는 `invoke_subagent`)으로 병렬 실행합니다.
   - 워커 실행 중 `#0 총괄디렉터`는 소스를 직접 수정하지 않습니다.
3. **Stage 3 — Independent Audit & Integration**
   - 자동 테스트 통과 확인 + 실GPU 시각 검수(`read_file`) + 독립 `[AUDITOR]`/`[ART-AUDITOR]` 승인 후 메인 통합.

---

## 3. Non-Negotiable Rules
- 동시에 실행 중인 워커 간 파일 쓰기 범위 중첩 금지.
- 제작 워커의 자가 `PASS` 금지(최대 상태 `AWAITING_AUDIT`).
- PowerShell 5.1에서 `&&` 금지(`;` + `$LASTEXITCODE` 확인).
