---
name: fast-dev
description: >-
  Fast, disciplined parallel development workflow for iterative implementation
  and verification without bloating diffs or context.
---

# Fast Agent Development Workflow

## 1. Speed & Discipline Rules
1. **타깃 열람:** 대형 파일 전체를 매번 읽지 말고 필요한 구간(`StartLine`/`EndLine`)만 정확히 읽습니다.
2. **독립 작업 병렬화:** 읽기/조사 및 파일 소유권이 분리된 모듈 수정은 병렬 호출 또는 병렬 워커로 처리합니다.
3. **빠른 루프 vs 최종 감사 분리:**
   - 반복 수정 중에는 변경 대상 모듈의 핵심 테스트만 빠르게 실행합니다.
   - 마일스톤 통합 시 전체 자동 QA + 실GPU 시각 육안 검수 + 독립 감사관 승인을 수행합니다.
4. **Windows PowerShell 5.1:** `&&` 대신 `;` 사용, `$LASTEXITCODE` 확인.

---

## 2. Project Module Map *(프로젝트 뼈대 확정 후 작성)*

| Domain | Owner | Path | Fast Check Command |
| :--- | :--- | :--- | :--- |
| *(TBD)* | *(TBD)* | *(TBD)* | *(TBD)* |
