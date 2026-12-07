#!/usr/bin/env bash
# 이슈 작업 시작 한 번에 — (new 면) 이슈 생성 → origin/prod 에서 이슈 브랜치 · 이슈별 작업 폴더(worktree) → push → 이슈 댓글
#   → 작업지시서 → 「새 이슈 세션에 줄 첫 지시」 출력. AI 작업 지침(docs/ai-work-guide.md) 3.1 · 3.2 를 그대로 실행한다.
#   스크립트는 AI 도구를 실행하지 않는다 — 원래 세션의 AI 가 자기 도구를 새 터미널 창에서 자동 진행으로 실행해(작업 폴더에서 ·
#   세션 이름 issue-<번호> · 원래 레포 폴더 접근 허용) 이 첫 지시를 프롬프트로 준다. 안 되면 세션 만들기 기능, 그것도 없으면
#   첫 지시를 사람에게 보여 주고 사람이 그 폴더에서 직접 연다 (PC 설정 없음).
#
#   bash scripts/start.sh <이슈 번호> <요약> [--from <원래 세션 ID>]                       있는 이슈로 시작
#   bash scripts/start.sh new <요약> --title "제목" --body-file <파일> [--from <ID>]        이슈를 만들고 시작 (본문은 3.1 형식)
#   bash scripts/start.sh open <번호> [--new] [--from <ID>]     이어서 할 지시만 출력 (--new: 새 세션용 첫 지시)
#   --from <ID>     원래 세션 ID — 작업지시서 2장 · 첫 지시에 넣는다(이슈 세션의 질문 · 보고가 갈 곳).
#                   안 주면 자리표시를 출력하고, 세션을 만드는 AI 가 채운다
#   --no-worktree   작업 폴더를 만들지 않고 이 폴더에서 브랜치로 바꿈 (미커밋 변경이 있으면 멈춤)
#   --dry-run       GitHub · git 을 바꾸지 않음 — 만들 이름 · 위치만 출력
#   <요약>: 영문 소문자 · 숫자 · - (예: title-limit) → 브랜치 issue/<번호>-<요약>
#   작업 폴더: 원래 레포 폴더 옆 ax-wt/<번호> · 작업지시서: ax-wt/handoff-<번호>.md (WORKTREE_DIR 로 바꿈)
#   예) bash scripts/start.sh 3 title-limit --from 1a2b3c4d
#       bash scripts/start.sh new title-limit --title "게시글 제목 100자 제한" --body-file /tmp/3.md
# 종료 코드: 0 성공 · 1 이미 있음(브랜치 · 폴더) · 2 인자 · git · GitHub 오류
set -uo pipefail
# WSL 에서 실행하면 git 로그인 · 경로가 달라 엉뚱한 결과가 난다 → 멈춤 (Git Bash 로 실행)
if [ "$(uname -s)" = Linux ] && grep -qi microsoft /proc/version 2>/dev/null && [ "${ALLOW_WSL:-0}" != 1 ]; then
  printf 'ERROR: %s\n' "WSL 에서 실행됐습니다. Git Bash 의 bash 로 실행하세요 — Git Bash 창에서 실행하거나, PowerShell · cmd 는 PATH 맨 앞에 C:\\Program Files\\Git\\bin 추가(README 「Windows 에서 실행」) 또는 scripts\\sh 사용" >&2; exit 2
fi

die()  { printf 'ERROR: %s\n' "$1" >&2; exit "${2:-2}"; }
usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; }

N="" SLUG="" TITLE="" BODY="" WT=1 DRY=0 NEWS=0 FROM=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --no-worktree) WT=0; shift ;;
    --new) NEWS=1; shift ;;
    --from) [ $# -ge 2 ] || die "--from 뒤에 원래 세션 ID 를 적으세요"; FROM="$2"; shift 2 ;;
    --no-open|--auto) die "$1 은 없앤 옵션입니다 — 스크립트는 창 · AI 도구를 열지 않고 첫 지시만 출력합니다 (지침 3.2)" ;;
    --dry-run) DRY=1; shift ;;
    --title) [ $# -ge 2 ] || die "--title 뒤에 제목을 적으세요"; TITLE="$2"; shift 2 ;;
    --body-file) [ $# -ge 2 ] || die "--body-file 뒤에 파일을 적으세요"; BODY="$2"; shift 2 ;;
    -*) die "알 수 없는 옵션: $1 (-h 로 사용법)" ;;
    *) if [ -z "$N" ]; then N="$1"; elif [ -z "$SLUG" ]; then SLUG="$1"; else die "인자가 너무 많습니다: $1"; fi; shift ;;
  esac
done
[ -z "$FROM" ] || [[ "$FROM" =~ ^[A-Za-z0-9][A-Za-z0-9._:-]{3,127}$ ]] || die "--from 은 원래 세션 ID(영문 · 숫자 · . _ : - · 4~128자)만: $FROM"
MODE=start
if [ "$N" = open ]; then
  [[ "$SLUG" =~ ^[0-9]+$ ]] || die "open 뒤에 이슈 번호를 적으세요: ${SLUG:-없음}"
  MODE=open; N="$SLUG"
else
  [ -n "$N" ] && [ -n "$SLUG" ] || { usage; die "이슈 번호(또는 new) · 요약이 필요합니다"; }
  [[ "$SLUG" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "요약은 영문 소문자 · 숫자 · - 만: $SLUG"
  if [ "$N" = new ]; then
    [ -n "$TITLE" ] && [ -n "$BODY" ] || die "new 에는 --title 과 --body-file 이 필요합니다 (본문은 지침 3.1 형식)"
    [ -s "$BODY" ] || die "본문 파일이 없거나 비어 있습니다: $BODY"
  else
    [[ "$N" =~ ^[0-9]+$ ]] || die "이슈 번호는 숫자 또는 new: $N"
    [ -z "$TITLE$BODY" ] || die "--title · --body-file 은 new 에만 씁니다"
  fi
fi

git rev-parse --show-toplevel >/dev/null 2>&1 || die "git 레포 안에서 실행하세요"
HERE="$(cd "$(dirname "$0")" && pwd)"
COMMON="$(git rev-parse --path-format=absolute --git-common-dir)" || die "git 폴더를 찾지 못했습니다"
MAIN="$(cd "$(dirname "$COMMON")" && pwd)"            # 원래 레포 폴더 (worktree 안에서 실행해도 같음)
WTBASE="${WORKTREE_DIR:-$(dirname "$MAIN")/ax-wt}"
winpath() { cygpath -w "$1" 2>/dev/null || printf '%s' "$1"; }

# 원래 세션 ID — 없으면 자리표시 (세션을 만드는 AI 가 자기 세션 ID 로 채운다)
FROMV="${FROM:-<원래 세션 ID — 이 지시를 주는 세션이 채움>}"

# 새 이슈 세션에 줄 첫 지시를 출력한다. 스크립트는 AI 도구를 열지 않는다(지침 3.2 「새 세션」).
# print_first <폴더> <이슈 번호> <제목> <할 일>
print_first() {
  local dirw inst; dirw="$(winpath "$1")"; inst="$(winpath "$MAIN")"
  echo "$3"
  echo "------------------------------------------------------------"
  echo "작업 폴더: $dirw (이슈 #$2)"
  echo "먼저 원래 레포 폴더 $inst 의 AGENTS.md 를 읽고 따를 것."
  echo "$4"
  echo "원래 세션 ID: $FROMV"
  echo "질문 · 확인 요청 · 결과 보고는 사람에게 묻지 말고 원래 세션으로 보낼 것 — 보고의 「사람이 할 일」 자리는 「원래 세션의 지시 대기」 (AGENTS 12 · 지침 3.2 「소통 규칙」)."
  echo "------------------------------------------------------------"
  echo "원래 세션: 자기 AI 도구를 새 터미널 창에서 자동 진행으로 실행해 이슈 세션을 연다 — 시작 폴더 $dirw · 세션 이름 issue-$2 · 추가 접근 경로는 원래 레포 폴더($inst)만 · 위 지시를 프롬프트로."
  echo "  시작 폴더가 해당 이슈 worktree인지 확인한다. worktree 상위 폴더나 다른 이슈 폴더는 추가하지 않는다. 상위 폴더의 작업지시서는 원래 세션이 필요한 내용을 읽어 전달한다."
  echo "  안 되면 도구의 세션 만들기 기능으로, 그것도 없거나 작업 폴더가 그 도구의 신뢰 폴더가 아니면 위 지시를 사람에게 보여 주고 사람이 그 폴더에서 직접 연다."
  echo "  새 창 세션은 원래 세션이 닫지 못할 수 있다 — 일이 끝나면 사람에게 창 닫기를 안내한다."
}

# 원래 레포 폴더를 최신 origin/prod 로 맞춘다 — 이슈 세션이 거기서 읽는 AGENTS.md · 지침이 옛것이 아니게 (#101).
# prod 브랜치 · 추적 파일 미커밋 변경 없음 · fast-forward 가능할 때만. 아니면 바꾸지 않고 경고만(진행은 계속). 추적 안 된 파일은 그대로.
sync_main() {
  local cur old new
  old="$(git -C "$MAIN" rev-parse --short=9 HEAD 2>/dev/null)" || return 0
  new="$(git -C "$MAIN" rev-parse --short=9 origin/prod 2>/dev/null)" || return 0
  [ "$old" = "$new" ] && return 0
  cur="$(git -C "$MAIN" branch --show-current 2>/dev/null)"
  if [ "$cur" != prod ]; then echo "주의: 원래 레포 폴더가 prod 가 아니라(${cur:-detached}) 최신 prod 로 맞추지 않습니다 — 지침이 옛것일 수 있음" >&2; return 0; fi
  if [ -n "$(git -C "$MAIN" status --porcelain --untracked-files=no)" ]; then echo "주의: 원래 레포 폴더에 커밋하지 않은 변경이 있어 최신 prod 로 맞추지 않습니다 (prod $old · origin/prod $new)" >&2; return 0; fi
  if ! git -C "$MAIN" merge-base --is-ancestor HEAD origin/prod; then echo "주의: 원래 레포 폴더 prod 가 origin/prod 와 갈라져 맞추지 않습니다 (prod $old · origin/prod $new)" >&2; return 0; fi
  if [ "$DRY" = 1 ]; then echo "[--dry-run] 원래 레포 폴더: prod $old → $new (맞출 예정)"; return 0; fi
  git -C "$MAIN" merge --quiet --ff-only origin/prod >/dev/null 2>&1 || { echo "주의: 원래 레포 폴더를 최신 prod 로 맞추지 못했습니다 (prod $old · origin/prod $new)" >&2; return 0; }
  echo "원래 레포 폴더: prod $old → $new"
}

# 작업지시서 (레포 밖 · 이 PC 경로). 요구사항 · 지침은 복사하지 않고 정본(GitHub 이슈 · 원래 레포 폴더)을 가리킨다.
write_handoff() {
  cat > "$HF" <<EOF
# 작업지시서 — 이슈 #$N $ITITLE

## 1. 기준 (복사본이 아니라 정본을 본다)
- 요구사항: GitHub 이슈 #$N 본문 + 댓글 — \`gh issue view $N --comments\`
  이슈 본문은 고치지 않는다. 추가 · 변경 사항은 댓글.
- 지침: 원래 레포 폴더의 AGENTS.md · docs/ai-work-guide.md (형상관리 작업 전 읽음).
  작업 폴더의 지침이 원래 레포 폴더 것과 다르면 원래 레포 폴더 것을 따른다.

## 2. 경로 (이 PC) · 원래 세션
- 원래 레포 폴더: $(winpath "$MAIN")
- 작업 폴더: $(winpath "$DIR")
- 브랜치: $B (origin/prod @ $BASE_SHA 에서 시작)
- 원래 세션 ID: $FROMV
- **질문은 원래 세션으로** — 질문 · 확인 요청 · 결과 보고는 사람에게 직접 묻지 않고 위 원래 세션에 세션 간 메시지로 보낸다.
  로그인 · 비밀번호 · 토큰 입력처럼 사람이 해야 하는 일도 원래 세션이 사람에게 안내한다.

## 3. 현재 상태
- $1

## 4. 다음 할 일
1. 1장의 지침과 이슈 #$N 본문 · 댓글을 읽는다.
2. 요구사항 · 완료 조건 · 바꿀 파일(예상) · 진행 상태를 짧게 정리해 **원래 세션에 보고**하고 멈춘다. 개발 · 커밋 · push · PR 은 지시받을 때만.
3. 최종 보고는 AGENTS 9번 형식(한 일 · 확인한 것 · 못 한 것 · 사람이 할 일)으로 원래 세션에 보내고, 「사람이 할 일」 자리에는 「원래 세션의 지시 대기」를 쓴다 — 필요한 사람 일은 원래 세션이 사람에게 안내한다.

## 5. 이 문서 갱신 (AI)
- 세션을 끝내거나 다른 창 · 세션으로 넘기기 전에 3장(한 일 · 커밋 여부 · 확인 결과 · 결정 대기)과 4장(다음 할 일)을 고친다.
- 중요한 결정은 이슈 #$N 댓글로도 남긴다 (이 파일은 이 PC에만 있다).
- 이슈 세션은 검수(qa) 머지까지만 연다. qa 머지가 끝나면 3 · 4장을 갱신하고 원래 세션이 이 세션을 닫는다. 운영 PR 은 원래 세션이 올린다(prod 충돌 · 재작업이면 \`start.sh open <번호> --new\` 로 다시 연다).
EOF
  echo "작업지시서: $(winpath "$HF")"
}

if [ "$MODE" = open ]; then
  git worktree prune 2>/dev/null
  git fetch --quiet origin 2>/dev/null && sync_main
  DIR="$WTBASE/$N"; B=""
  if [ ! -d "$DIR" ]; then
    B="$(git for-each-ref --format='%(refname:short)' "refs/heads/issue/$N-*" | head -1)"
    if [ -z "$B" ]; then
      git fetch --quiet origin 2>/dev/null
      B="$(git for-each-ref --format='%(refname:short)' "refs/remotes/origin/issue/$N-*" | head -1)"; B="${B#origin/}"
      [ -n "$B" ] || die "#$N 작업 폴더도 이슈 브랜치도 없습니다 — start.sh $N <요약> 으로 시작하세요" 1
      git branch --quiet --track "$B" "origin/$B" || die "브랜치를 가져오지 못했습니다: $B"
    fi
    if [ "$DRY" = 1 ]; then echo "[--dry-run] 작업 폴더 다시 만듦: $DIR ← $B"
    else mkdir -p "$WTBASE"; git worktree add --quiet "$DIR" "$B" || die "작업 폴더를 다시 만들지 못했습니다: $DIR"; echo "작업 폴더를 다시 만들었습니다: $(winpath "$DIR") ← $B"; fi
  fi
  HF="$WTBASE/handoff-$N.md"
  if [ ! -f "$HF" ] && [ "$DRY" = 0 ]; then
    B="${B:-$(git -C "$DIR" branch --show-current)}"
    BASE_SHA="$(git merge-base "$B" origin/prod 2>/dev/null | cut -c1-9)"
    ITITLE="(제목 · 요구사항은 GitHub 이슈 #$N)"
    write_handoff "작업지시서가 없어 다시 만듦. 브랜치 커밋 $(git rev-list --count "origin/prod..$B" 2>/dev/null || echo '?')개 · 미커밋 변경 $(git -C "$DIR" status --porcelain | wc -l | tr -d ' ')건. 진행 내용은 이슈 #$N 댓글 · git log 로 확인."
  fi
  if [ "$NEWS" = 1 ]; then
    print_first "$DIR" "$N" "새 이슈 세션에 줄 첫 지시 (#$N 이어서 · 새 세션):" "$(winpath "$HF") 작업지시서를 읽고(3장 · 4장 갱신분 포함) 4장 「다음 할 일」을 진행해."
  else
    echo "이어서 할 지시 (#$N 이슈 세션에 그대로 보냄):"
    echo "  「$(winpath "$HF") 작업지시서를 다시 읽고(3장 · 4장 갱신분 포함) 4장 「다음 할 일」을 진행해. 질문 · 보고는 원래 세션($FROMV)으로.」"
  fi
  exit 0
fi

git fetch --quiet --prune origin || die "git fetch 실패 (GitHub 연결 확인)"
git rev-parse --verify --quiet origin/prod >/dev/null || die "origin/prod 를 찾을 수 없습니다"
BASE_SHA="$(git rev-parse --short=9 origin/prod)"
sync_main
if [ "$WT" = 0 ] && [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  die "이 폴더에 커밋하지 않은 변경이 있습니다 — 작업 폴더(worktree)로 시작하거나 정리 후 다시" 1
fi

if [ "$DRY" = 1 ]; then
  NN="$([ "$N" = new ] && echo '<번호>' || echo "$N")"
  echo "[--dry-run] 이슈: $([ "$N" = new ] && echo "새로 만듦 「$TITLE」" || echo "#$N")"
  echo "브랜치: issue/$NN-$SLUG ← origin/prod @ $BASE_SHA"
  [ "$WT" = 1 ] && echo "작업 폴더: $WTBASE/$NN" || echo "작업 폴더: 만들지 않음 (이 폴더에서 브랜치 전환)"
  echo "작업지시서: $WTBASE/handoff-$NN.md"
  exit 0
fi

# shellcheck disable=SC1091
. "$HERE/gh-lib.sh" || die "GitHub 준비 실패"
gh_auth_check || exit 2
gh_need_perm write "이슈 · 브랜치 생성" || exit 2

# ---- 1. 이슈 ----
if [ "$N" = new ]; then
  URL="$(gh_ issue create --title "$TITLE" --body-file "$BODY")" || die "이슈를 만들지 못했습니다"
  N="${URL##*/}"; ITITLE="$TITLE"; echo "이슈 #$N 생성: $TITLE"
else
  ST="$(gh_ issue view "$N" --json state,title --jq '.state + "\t" + .title')" || die "이슈 #$N 을 읽지 못했습니다"
  [ "${ST%%$'\t'*}" = OPEN ] || die "이슈 #$N 이 열려 있지 않습니다 (${ST%%$'\t'*})" 1
  ITITLE="${ST#*$'\t'}"; echo "이슈 #$N: $ITITLE"
fi
B="issue/$N-$SLUG"

# ---- 2. 브랜치 · 작업 폴더 ----
[ -z "$(git ls-remote --heads origin "refs/heads/issue/$N-*")" ] || die "원격에 #$N 이슈 브랜치가 이미 있습니다: $(git ls-remote --heads origin "refs/heads/issue/$N-*" | sed 's#.*refs/heads/##' | tr '\n' ' ')" 1
git rev-parse --verify --quiet "refs/heads/$B" >/dev/null && die "로컬에 $B 브랜치가 이미 있습니다" 1
if [ "$WT" = 1 ]; then
  DIR="$WTBASE/$N"
  [ ! -e "$DIR" ] || die "작업 폴더가 이미 있습니다: $DIR" 1
  mkdir -p "$WTBASE" || die "작업 폴더 위치를 만들 수 없습니다: $WTBASE"
  git worktree add --quiet --no-track -b "$B" "$DIR" origin/prod || die "작업 폴더 생성 실패"
else
  DIR="$(git rev-parse --show-toplevel)"
  git switch --quiet --no-track -c "$B" origin/prod || die "브랜치 생성 실패"
fi
git -C "$DIR" push --quiet -u origin "$B" 2>/dev/null || die "push 실패: $B"
echo "브랜치 $B ← origin/prod @ $BASE_SHA · push 완료"

# ---- 3. 이슈 댓글 ----
gh_ issue comment "$N" --body "작업 시작 — 브랜치 \`$B\` (origin/prod @ $BASE_SHA)" >/dev/null || echo "주의: 이슈 댓글 실패" >&2

# ---- 4. 작업지시서 ----
HF="$WTBASE/handoff-$N.md"; mkdir -p "$WTBASE"
if [ -e "$HF" ]; then echo "작업지시서가 이미 있어 그대로 둡니다: $(winpath "$HF")"
else write_handoff "작업 시작. 아직 변경 없음."; fi

echo
print_first "$DIR" "$N" "새 이슈 세션에 줄 첫 지시 (#$N):" "$(winpath "$HF") 작업지시서를 읽고 4장 「다음 할 일」을 진행해."
echo "이어서 지시할 때: bash scripts/start.sh open $N (새 세션으로: open $N --new)"
exit 0
