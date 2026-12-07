#!/usr/bin/env bash
# PR 브리핑 · 승인 — 릴리스 담당용. qa · prod 로 올라온 열린 PR 을 모아 보여 주고, 고른 것만 승인(· 머지)한다.
# AI 작업 지침(docs/ai-work-guide.md) 3.10. 사람이 「PR 브리핑해」 → AI 가 list 로 브리핑 → 대상별 체크 목록으로 고르게 함
#   → 사람이 PR 마다 승인 · 머지 / 취소 / 보류 중 고르고 사유를 적음 → 그대로 실행. AI 가 스스로 고르지 않는다.
#
#   bash scripts/review.sh brief [qa|prod]               **브리핑 표 (고정 형식) — AI 는 출력을 그대로 보여 준다** (바꾸지 않음)
#   bash scripts/review.sh brief --dialog [questions|schema|codex]   선택 창 정의 — 쓰는 AI 도구 형식으로 골라 그대로 넘긴다
#        questions: {questions:[{header, options:[{label, preview}]}]} (탭 · 미리보기 · 메모) · 창 하나 = 한 줄 · PR 4개까지
#        schema   : {message, requestedSchema:{properties:{<대상>_<이슈 번호>: enum + 카드(description), <대상>_<이슈 번호>_reason}}} · 대상 하나 = 한 줄
#        codex: request_user_input 인자 JSON · 한 줄에 질문 최대 3개 · 카드와 승인 SHA 포함
#   bash scripts/review.sh list [qa|prod]                 열린 PR 브리핑 (기본: qa · prod 둘 다) — 바꾸지 않음
#   bash scripts/review.sh show <PR 번호> [<번호> …]      브리핑 재료 — PR · 연결 이슈 본문 · 바뀐 파일 · 변경 내용 (바꾸지 않음)
#   bash scripts/review.sh approve <qa|prod> pr:<PR 번호> --head <브리핑 SHA>   승인 (자기 PR 은 댓글로 기록)
#   bash scripts/review.sh reject <qa|prod> <이슈 번호> [<번호> …] --reason "사유"   취소 — PR 닫기 · 사유 댓글 (이슈 브랜치는 남김)
#   bash scripts/review.sh hold <qa|prod> <이슈 번호> [<번호> …] --reason "사유"     보류 — PR 열어 둠 · 사유 댓글 (다음 브리핑에 표시)
#   취소 · 보류 번호는 이슈 번호다. 승인은 브리핑에 나온 pr:<PR 번호>와 전체 HEAD SHA를 사용한다.
#   --reason    사유 — PR 리뷰 의견 칸(승인 = Approve · 취소 = Request changes · 보류 = Comment)에 남김 · 이슈 댓글에도.
#               자기 PR 은 GitHub 이 리뷰를 막아 PR 댓글로 남김 (approve 는 선택 · reject · hold 는 필수)
#   --merge     승인한 뒤 머지까지 — qa · prod 머지는 이 명령으로만 (Merge commit · 승인 뒤 상태를 다시 읽어 머지 가능일 때만 ·
#               브랜치 삭제: conflict/ · 이슈 → prod 는 켬 · 이슈 댓글). prod 머지 뒤 태그 · Release 는 release.sh PROD
#               브랜치를 지우기 전에 작업 폴더 확인(#100): conflict/ 가 체크아웃돼 있거나 미커밋 변경이면 멈춤 ·
#               prod 머지의 이슈 작업 폴더는 깨끗하면 git worktree remove 후 진행
#   --dry-run   GitHub 을 바꾸지 않음 — 할 일만 출력
#   예) bash scripts/review.sh list
#       bash scripts/review.sh approve qa pr:43 --head <브리핑의 전체 SHA> --merge --reason "검수 확인"
#
# list 한 줄: 대상 · PR 번호 · 연결 이슈 · 제목 · 작성자 · 작성일 · 머지 가능 · 리뷰 · 혼입 · 보안 · 빌드 결과(본문 줄)
# 브리핑은 list + 건별 show 를 읽고 지침 3.10 형식(PR 마다 표 · 배경 · 변경 · 확인)으로 쓴다.
# SHOW_LINES  show 의 변경 내용 최대 줄 수 (기본 120)
# prod PR 은 승인 = 운영 범위 지정이다 (지침 1장 6). 승인 권한은 실행한 사람의 gh 로그인 권한 — 없으면 GitHub 이 막는다.
# 종료 코드: 0 성공 · 1 승인 · 머지 실패(보고하고 멈춤) · 2 인자 · GitHub 오류
set -uo pipefail
# WSL 에서 실행하면 git 로그인 · 경로가 달라 엉뚱한 결과가 난다 → 멈춤 (Git Bash 로 실행)
if [ "$(uname -s)" = Linux ] && grep -qi microsoft /proc/version 2>/dev/null && [ "${ALLOW_WSL:-0}" != 1 ]; then
  printf 'ERROR: %s\n' "WSL 에서 실행됐습니다. Git Bash 의 bash 로 실행하세요 — Git Bash 창에서 실행하거나, PowerShell · cmd 는 PATH 맨 앞에 C:\\Program Files\\Git\\bin 추가(README 「Windows 에서 실행」) 또는 scripts\\sh 사용" >&2; exit 2
fi

die()  { printf 'ERROR: %s\n' "$1" >&2; exit "${2:-2}"; }
usage() { sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; }

CMD="${1:-}"; [ $# -gt 0 ] && shift
TGTS=() NUMS=() MERGE=0 DRY=0 REASON="" DIALOG=0 DFMT=questions EXPECTED_HEAD=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --merge) MERGE=1; shift ;;
    --dry-run) DRY=1; shift ;;
    --head) [ $# -ge 2 ] && [ -z "$EXPECTED_HEAD" ] && [[ "$2" =~ ^[0-9a-f]{40}$ ]] || die "--head 에 브리핑의 전체 SHA 하나를 적으세요"; EXPECTED_HEAD="$2"; shift 2 ;;
    --dialog) DIALOG=1; shift; case "${1:-}" in questions|schema|codex) DFMT="$1"; shift ;; esac ;;
    --reason) [ $# -ge 2 ] || die "--reason 뒤에 사유를 적으세요"; REASON="$2"; shift 2 ;;
    qa|prod) TGTS+=("$1"); shift ;;
    pr:[0-9]*) NUMS+=("$1"); shift ;;
    \#[0-9]*|[0-9]*) n="${1#\#}"; [[ "$n" =~ ^[0-9]+$ ]] || die "이슈 번호는 숫자만: $1"; NUMS+=("$n"); shift ;;
    *) die "알 수 없는 인자: $1 (-h 로 사용법)" ;;
  esac
done
case "$CMD" in list|show|brief|approve|reject|hold) ;; -h|--help|"") usage; exit 0 ;; *) die "명령은 list · show · brief · approve · reject · hold: $CMD" ;; esac
case "$CMD" in reject|hold) [ -n "$REASON" ] || die "$CMD 는 사유가 필요합니다 — --reason \"사유\"" ;; esac
if [ "$CMD" = brief ] && [ "$DFMT" = codex ]; then
  for n in "${NUMS[@]}"; do
    [[ "$n" =~ ^[0-9]+$ ]] || die "Codex 브리핑의 번호는 이슈 번호를 적으세요: $n"
  done
fi
if [ "$CMD" = approve ]; then
  [ "${#TGTS[@]}" = 1 ] && [ "${#NUMS[@]}" = 1 ] && [[ "${NUMS[0]:-}" =~ ^pr:[0-9]+$ ]] && [ -n "$EXPECTED_HEAD" ] \
    || die "브리핑의 승인 대상이 필요합니다 — review.sh approve <qa|prod> pr:<PR 번호> --head <전체 SHA>"
else
  [ -z "$EXPECTED_HEAD" ] || die "--head 는 approve 에서만 씁니다"
fi
[ "${#TGTS[@]}" -gt 0 ] || TGTS=(qa prod)

HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
# 임시 폴더 정리 (#102) — 남은 백그라운드 작업을 기다리고, 다른 프로세스가 폴더를 잠깐 잡고 있으면(Windows: Device or resource busy)
# 0.5초 간격으로 다시 지운다. 끝내 못 지우면 주의 한 줄만 낸다. 종료 코드는 바꾸지 않는다.
rm_tmp() { local i; wait 2>/dev/null; for i in 1 2 3 4 5 6; do rm -rf "$TMP" 2>/dev/null; [ -e "$TMP" ] || return 0; sleep 0.5; done; echo "주의: 임시 폴더를 지우지 못함 $TMP" >&2; }
trap rm_tmp EXIT
# shellcheck disable=SC1091
. "$HERE/gh-lib.sh" || die "GitHub 준비 실패"
gh_auth_check || exit 2
case "$CMD" in approve|reject|hold) [ "$DRY" = 1 ] || gh_need_perm maintain "qa · prod PR $CMD(릴리스 담당)" || exit 2 ;; esac
ME="$(gh_ api user --jq .login)" || die "로그인 계정을 읽지 못했습니다"

if [ "$CMD" = list ]; then
  echo "PR 브리핑 — $(date '+%Y-%m-%d %H:%M') · 승인 계정: $ME"
  for t in "${TGTS[@]}"; do
    echo; echo "## → $t"
    rows="$(gh_ pr list --base "$t" --state open --json number,title,author,createdAt,headRefName,body,mergeable,reviewDecision,comments,reviews \
      --jq 'sort_by(.number) | .[] | [ (.number|tostring), .headRefName, .title, .author.login, .createdAt[0:10], .mergeable, .reviewDecision,
                   ((.body // "") | [scan("(?:혼입 검사|보안 검사|빌드 확인): [^\n]*")] | join(" / ")),
                   ([.comments[]?, .reviews[]? | .body | select(startswith("릴리스 담당 보류")) | gsub("\n"; " ")] | last) ]
                 | map(if . == null or . == "" then "-" else . end) | @tsv')" || die "PR 목록을 읽지 못했습니다"
    if [ -z "$rows" ]; then echo "  (열린 PR 없음)"; continue; fi
    printf '%s\n' "$rows" | while IFS=$'\t' read -r num head title author since mg rv checks held; do
      iss="$(printf '%s' "$head" | sed -nE 's#^(issue|hotfix|conflict)/([0-9]+)-.*#\#\2#p')"
      [ -n "$iss" ] || iss="$(printf '%s' "$title" | grep -oE '#[0-9]+' | head -1)"
      printf '  - PR #%s · %s · %s · 작성 %s · %s · 머지 %s · 리뷰 %s\n' "$num" "${iss:-?}" "$title" "$author" "$since" \
        "$([ "$mg" = MERGEABLE ] && echo 가능 || echo "$mg")" "$([ "$rv" = APPROVED ] && echo 승인됨 || echo 아직)"
      [ "$checks" = - ] && checks=""
      [ "$held" = - ] || printf '      ⏸ %s\n' "$held"
      printf '      검사: %s\n' "${checks:-(본문에 검사 결과 없음 — scripts/pr.sh 로 올린 PR 이 아님)}"
    done
  done
  echo; echo "고를 때: 대상(qa · prod)별로 승인할 PR 번호를 고른다 → bash scripts/review.sh approve <번호…> [--merge]"
  exit 0
fi

if [ "$CMD" = show ]; then
  [ "${#NUMS[@]}" -gt 0 ] || die "볼 PR 번호를 적으세요"
  sfail=0
  for n in "${NUMS[@]}"; do
    gh_ pr view "$n" --json number,title,author,createdAt,baseRefName,headRefName,url,body,mergeable,reviewDecision,additions,deletions,files --jq '
      "PR #\(.number) · \(.title)",
      "대상: \(.headRefName) → \(.baseRefName) · 작성 \(.author.login) · \(.createdAt[0:10]) · 머지 \(.mergeable) · 리뷰 \(if (.reviewDecision // "") == "" then "아직" else .reviewDecision end) · +\(.additions) -\(.deletions)",
      "PR: \(.url)",
      "검사: \((.body // "") | [scan("(?:혼입 검사|보안 검사|빌드 확인): [^\n]*")] | join(" / "))",
      "@@files",
      (.files[] | "  \(.path)  +\(.additions) -\(.deletions)")' > "$TMP/pr.txt" || { echo "PR #$n: 읽지 못함" >&2; sfail=1; continue; }
    head="$(sed -n '2s/^대상: \([^ ]*\) .*/\1/p' "$TMP/pr.txt")"; title="$(sed -n '1s/^PR #[0-9]* · //p' "$TMP/pr.txt")"
    iss="$(printf '%s' "$head" | sed -nE 's#^(issue|hotfix|conflict)/([0-9]+)-.*#\2#p')"
    [ -n "$iss" ] || iss="$(printf '%s' "$title" | grep -oE '#[0-9]+' | head -1 | tr -d '#')"
    echo "=================================================================="
    sed '/^@@files$/,$d' "$TMP/pr.txt"
    if [ -n "$iss" ]; then
      echo; echo "--- 이슈 #$iss"
      gh_ issue view "$iss" --json title,url,body --jq '"제목: \(.title)\n주소: \(.url)\n\n\(.body // "(본문 없음)")"' 2>/dev/null || echo "(이슈를 읽지 못함)"
    fi
    echo; echo "--- 바뀐 파일"
    sed '1,/^@@files$/d' "$TMP/pr.txt"
    echo; echo "--- 변경 내용 (앞 ${SHOW_LINES:-120}줄)"
    gh_ pr diff "$n" 2>/dev/null | grep -vE '^(index |diff --git )' | head -n "${SHOW_LINES:-120}"
    echo
  done
  exit "$sfail"
fi

# ---- brief — 브리핑 표 · 선택 창을 고정 형식으로 만든다 (AI 가 다시 쓰지 않는다 · 지침 3.10) ----
if [ "$CMD" = brief ]; then
  export LC_ALL=C.UTF-8   # 한글을 글자 단위로 자르기
  # 속도(#62): GitHub 조회를 PR 마다 하지 않고 모아서 한 번에 — 열린 PR 전부(GraphQL 1번) · 연결 이슈 전부(1번) ·
  # 새 API 확인용 diff 는 동시에. 최신 QAS 태그는 로컬에 있으면 fetch 생략. 출력(표 · 선택 창)은 그대로.
  REPO="$(gh_repo)" || die "origin 주소를 읽지 못했습니다"
  git ls-remote --tags --refs origin 'refs/tags/QAS-*' > "$TMP/qtags" 2>/dev/null &
  qpid=$!
  gq='query($o:String!,$r:String!){repository(owner:$o,name:$r){'
  for t in "${TGTS[@]}"; do
    gq="$gq b_$t: pullRequests(baseRefName:\"$t\", states:OPEN, first:100){nodes{number title url createdAt headRefName headRefOid mergeable isDraft additions deletions author{login} body labels(first:50){nodes{name}} comments(last:100){nodes{body}} reviews(last:100){nodes{body}} commits(first:250){nodes{commit{messageHeadline}}} files(first:100){nodes{path}}}}"
  done
  gq="$gq}}"
  gh_ api graphql -f query="$gq" -F o="${REPO%%/*}" -F r="${REPO#*/}" --jq '
    .data.repository | to_entries[] | (.key | ltrimstr("b_")) as $t | .value.nodes[] |
      "@@@@PR \($t) \(.number)",
      "title=\(.title)", "author=\(.author.login // "ghost")", "date=\(.createdAt[5:10] | sub("-"; "/"))", "head=\(.headRefName)",
      "sha=\(.headRefOid)", "mg=\(.mergeable)", "draft=\(.isDraft)", "add=\(.additions)", "del=\(.deletions)", "url=\(.url)",
      "demo=\([.labels.nodes[].name] | index("시연용") != null)",
      "mix=\((.body // "") | [scan("혼입 검사: [^\n]*")] | first // "")",
      "sec=\((.body // "") | [scan("보안 검사: [^\n]*")] | first // "")",
      "build=\((.body // "") | [scan("빌드 확인: [^\n]*")] | first // "")",
      "hold=\([.comments.nodes[]?, .reviews.nodes[]? | .body | select(startswith("릴리스 담당 보류")) | gsub("\n"; " ")] | last // "")",
      "commits=\([.commits.nodes[].commit.messageHeadline | select(startswith("Merge ") | not) | sub("^#[0-9]+ "; "")] | join(" ¦ "))",
      (.files.nodes[] | "file=\(.path)")' > "$TMP/prs.txt" || die "PR 목록을 읽지 못했습니다"
  # PR 마다 파일 하나 (pr-<번호>.kv) · 대상별 번호 목록 (nums-<대상>)
  awk -v d="$TMP" '/^@@@@PR /{f=d "/pr-" $3 ".kv"; print $3 >> (d "/nums-" $2); printf "" > f; next} {print >> f}' "$TMP/prs.txt"
  # 연결 이슈 번호 · 새 API 확인이 필요한 PR (BE 운영 코드) — 한 번 훑기
  ISSN=(); BEPR=()
  for f in "$TMP"/pr-*.kv; do
    [ -e "$f" ] || continue
    n="${f##*/pr-}"; n="${n%.kv}"; h="" tl="" be=0
    while IFS= read -r l; do
      case "$l" in head=*) [ -n "$h" ] || h="${l#head=}" ;; title=*) [ -n "$tl" ] || tl="${l#title=}" ;; file=backend/src/main/*) be=1 ;; esac
    done < "$f"
    i=""; [[ "$h" =~ ^(issue|hotfix|conflict)/([0-9]+)- ]] && i="${BASH_REMATCH[2]}"
    [ -n "$i" ] || { [[ "$tl" =~ \#([0-9]+) ]] && i="${BASH_REMATCH[1]}"; }
    [ -z "$i" ] || ISSN+=("$i")
    [ "$be" = 0 ] || BEPR+=("$n")
  done
  # 새 API 확인용 diff — 동시에
  for n in "${BEPR[@]+"${BEPR[@]}"}"; do gh_ pr diff "$n" > "$TMP/diff-$n" 2>/dev/null & done
  # 연결 이슈 — 한 번에 (실패하면 그 이슈만 하나씩)
  if [ "${#ISSN[@]}" -gt 0 ]; then
    iq='query($o:String!,$r:String!){repository(owner:$o,name:$r){'
    for i in $(printf '%s\n' "${ISSN[@]}" | sort -un); do iq="$iq i$i: issueOrPullRequest(number:$i){... on Issue{number title body}}"; done
    iq="$iq}}"
    gh_ api graphql -f query="$iq" -F o="${REPO%%/*}" -F r="${REPO#*/}" --jq '
      .data.repository | to_entries[] | select(.value.number != null) | .value |
        "@@@@ISS \(.number)", "ititle=\(.title)", "@@", (.body // "")' > "$TMP/iss-all.txt" 2>/dev/null || true
    awk -v d="$TMP" '/^@@@@ISS /{f=d "/iss-" $2 ".txt"; printf "" > f; next} {print >> f}' "$TMP/iss-all.txt"
    for i in $(printf '%s\n' "${ISSN[@]}" | sort -un); do
      [ -e "$TMP/iss-$i.txt" ] || gh_ issue view "$i" --json title,body --jq '"ititle=\(.title)", "@@", (.body // "")' > "$TMP/iss-$i.txt" 2>/dev/null || true
    done
  fi
  wait "$qpid" 2>/dev/null || true
  LASTQ="$(sed 's#.*refs/tags/##' "$TMP/qtags" | grep -E '^QAS-[0-9]{8}-[0-9]{2}$' | sort | tail -1)"
  if [ -n "$LASTQ" ] && ! git rev-parse --verify --quiet "refs/tags/$LASTQ" >/dev/null; then
    git fetch --quiet origin "refs/tags/$LASTQ:refs/tags/$LASTQ" 2>/dev/null || true
  fi
  wait
  cell() { printf '%s' "$1" | tr '\n\t' '  ' | sed 's/|/\\|/g'; }                     # 표 칸 (| 이스케이프)
  cut1() { local s; s="$(printf '%s' "$1" | tr '\n\t' '  ' | sed 's/  */ /g; s/^ //; s/ $//')"
           [ "${#s}" -le "$2" ] && printf '%s' "$s" || printf '%s…' "${s:0:$2}"; }
  wrapc() {  # wrapc <너비> <텍스트> — 카드용 줄바꿈 (이어지는 줄은 10칸 들여쓰기)
    local w="$1" t; t="$(printf '%s' "$2" | tr '\n\t' '  ' | sed 's/  */ /g; s/^ //; s/ $//')"; local out="" line=""
    for word in $t; do
      if [ -z "$line" ]; then line="$word"; elif [ $(( ${#line} + 1 + ${#word} )) -le "$w" ]; then line="$line $word"
      else out="$out${out:+$'\n'          }$line"; line="$word"; fi
    done
    printf '%s' "$out${out:+${line:+$'\n'          }}$line"
  }
  first1() { printf '%s' "$1" | tr '\n' ' ' | sed -E 's/([.。]|다\.)( |$).*/\1/'; }
  jesc() { local s="$1"; s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\t'/ }"; s="${s//$'\r'/}"; s="${s//$'\n'/\\n}"; printf '%s' "$s"; }
  # 위 함수와 같은 결과를 변수로 (속도 · #62). 지역 변수는 __ 로 시작(부른 쪽 변수 이름과 겹치면 값이 사라짐).
  sq_v() { local __q="${2//[$'\n\t']/ }"; while [[ "$__q" == *"  "* ]]; do __q="${__q//  / }"; done
           __q="${__q# }"; __q="${__q% }"; printf -v "$1" '%s' "$__q"; }                      # tr '\n\t' '  ' | sed 's/  */ /g; s/^ //; s/ $//'
  cell_v() { local __e="${2//[$'\n\t']/ }" __bar='\|'; __e="${__e//|/$__bar}"; printf -v "$1" '%s' "$__e"; }
  cut1_v() { local __c; sq_v __c "$2"; if [ "${#__c}" -le "$3" ]; then printf -v "$1" '%s' "$__c"; else printf -v "$1" '%s…' "${__c:0:$3}"; fi; }
  wrapc_v() { local __w="$2" __t __o="" __l=""; sq_v __t "$3"
    for word in $__t; do
      if [ -z "$__l" ]; then __l="$word"; elif [ $(( ${#__l} + 1 + ${#word} )) -le "$__w" ]; then __l="$__l $word"
      else __o="$__o${__o:+$'\n'          }$__l"; __l="$word"; fi
    done
    printf -v "$1" '%s' "$__o${__o:+${__l:+$'\n'          }}$__l"; }
  first1_v() { local __f="${2//$'\n'/ }" __o="" __r; __r="$__f"   # 처음으로 뒤가 공백 · 끝인 [.。] 까지
    local __p1 __p2 __p __d
    while :; do
      __p1="${__r%%.*}"; __p2="${__r%%。*}"
      [ "$__p1" != "$__r" ] || [ "$__p2" != "$__r" ] || break
      if [ "${#__p1}" -le "${#__p2}" ]; then __p="$__p1" __d="."; else __p="$__p2" __d="。"; fi
      __o="$__o$__p$__d"; __r="${__r:$(( ${#__p} + 1 ))}"
      if [ -z "$__r" ] || [ "${__r:0:1}" = " " ]; then printf -v "$1" '%s' "$__o"; return; fi
    done
    printf -v "$1" '%s' "$__f"; }
  jesc_v() { local __j="$2"; __j="${__j//\\/\\\\}"; __j="${__j//\"/\\\"}"; __j="${__j//$'\t'/ }"; __j="${__j//$'\r'/}"; __j="${__j//$'\n'/\\n}"; printf -v "$1" '%s' "$__j"; }
  : > "$TMP/md"; : > "$TMP/dlg"; : > "$TMP/dlg-schema"; : > "$TMP/dlg-codex"; cnt_all=0; cnt_fail=0; cnt_warn=0; cnt_demo=0; summary_t=""
  for t in "${TGTS[@]}"; do
    nums="$(sort -n "$TMP/nums-$t" 2>/dev/null)"
    # 같은 이슈 · 대상에 conflict/ PR 이 열려 있으면 원 PR 은 뺀다 — conflict PR 머지로 함께 머지된다 (#92)
    declare -A CONF=() ORIG=() SHA=() DEMO=(); keep=""
    for n in $nums; do
      h="" s="" d=""
      while IFS= read -r l; do case "$l" in head=*) h="${h:-${l#head=}}" ;; sha=*) s="${s:-${l#sha=}}" ;; demo=*) d="${d:-${l#demo=}}" ;; esac; done < "$TMP/pr-$n.kv"
      SHA[$n]="$s"; DEMO[$n]="$d"
      [[ "$h" =~ ^conflict/([0-9]+)- ]] && CONF[${BASH_REMATCH[1]}]="$n"
    done
    for n in $nums; do
      h=""; while IFS= read -r l; do case "$l" in head=*) h="${l#head=}"; break ;; esac; done < "$TMP/pr-$n.kv"
      if [[ "$h" =~ ^issue/([0-9]+)- ]] && [ -n "${CONF[${BASH_REMATCH[1]}]:-}" ]; then ORIG[${BASH_REMATCH[1]}]="$n"; continue; fi
      keep="$keep${keep:+$'
'}$n"
    done
    nums="$keep"
    if [ "$DIALOG" = 1 ] && [ "$DFMT" = codex ] && [ "${#NUMS[@]}" -gt 0 ]; then
      keep=""
      for n in $nums; do
        h=""; tl=""
        while IFS= read -r l; do
          case "$l" in head=*) h="${h:-${l#head=}}" ;; title=*) tl="${tl:-${l#title=}}" ;; esac
        done < "$TMP/pr-$n.kv"
        i=""
        if [[ "$h" =~ ^(issue|hotfix|conflict)/([0-9]+)- ]]; then i="${BASH_REMATCH[2]}"
        elif [[ "$tl" =~ \#([0-9]+) ]]; then i="${BASH_REMATCH[1]}"; fi
        for wanted in "${NUMS[@]}"; do
          [ "$i" = "$wanted" ] || continue
          keep="$keep $n"; break
        done
      done
      nums="$keep"
    fi
    # prod: 함께 열린 PR 끼리 차례 머지 충돌 (시연용 제외) — 커밋이 없으면 가져온다
    if [ "$t" = prod ]; then
      for n in $nums; do git cat-file -e "${SHA[$n]}^{commit}" 2>/dev/null || git fetch --quiet origin "refs/pull/$n/head" 2>/dev/null; done
    fi
    n_t="$(printf '%s\n' "$nums" | grep -c '[0-9]')"
    summary_t="$summary_t${summary_t:+ · }$t ${n_t}건"
    if [ "$t" = qa ]; then { echo "### 🟡 qa · 검수 반영 (${n_t}건)"; echo; } >> "$TMP/md"
    else { echo "### 🔴 prod · 운영 범위 지정 (${n_t}건${LASTQ:+, 최신 검수 \`$LASTQ\`})"; echo; } >> "$TMP/md"; fi
    if [ "$n_t" = 0 ]; then { echo "(열린 PR 없음)"; echo; } >> "$TMP/md"; continue; fi
    ico="$([ "$t" = qa ] && echo 🟡 || echo 🔴)"; qs=""; nq=0
    for n in $nums; do
      cnt_all=$((cnt_all+1))
      [ -s "$TMP/pr-$n.kv" ] || { echo "PR #$n: 읽지 못함" >&2; continue; }
      title="" author="" date="" head="" sha="" mg="" draft="" add="" del="" url="" demo="" mix="" sec="" build="" hold="" commits="" files=""
      while IFS= read -r l; do
        case "$l" in
          title=*) title="${title:-${l#title=}}" ;; author=*) author="${author:-${l#author=}}" ;; date=*) date="${date:-${l#date=}}" ;;
          head=*) head="${head:-${l#head=}}" ;; sha=*) sha="${sha:-${l#sha=}}" ;; mg=*) mg="${mg:-${l#mg=}}" ;;
          draft=*) draft="${draft:-${l#draft=}}" ;; add=*) add="${add:-${l#add=}}" ;; del=*) del="${del:-${l#del=}}" ;;
          url=*) url="${url:-${l#url=}}" ;; demo=*) demo="${demo:-${l#demo=}}" ;; mix=*) mix="${mix:-${l#mix=}}" ;;
          sec=*) sec="${sec:-${l#sec=}}" ;; build=*) build="${build:-${l#build=}}" ;; hold=*) hold="${hold:-${l#hold=}}" ;;
          commits=*) commits="${commits:-${l#commits=}}" ;; file=*) files="$files${files:+$'\n'}${l#file=}" ;;
        esac
      done < "$TMP/pr-$n.kv"
      nfile=0 f_doc=0 f_fe=0 f_be=0 f_test=0 f_cfg=0 f_lib=0 f_yml=0
      while IFS= read -r f; do
        [ -n "$f" ] || continue; nfile=$((nfile+1))
        [[ "$f" =~ ^(docs/|README|.*\.md$) ]] && f_doc=1
        [[ "$f" == frontend/* ]] && f_fe=1
        [[ "$f" == backend/src/main/* ]] && f_be=1
        [[ "$f" == backend/src/test/* ]] && f_test=1
        [[ "$f" =~ ^(scripts/|\.github/|AGENTS\.md|.*\.gradle$|.*package(-lock)?\.json$|.*application.*\.ya?ml$) ]] && f_cfg=1
        [[ "$f" =~ (^|/)build\.gradle$|(^|/)package(-lock)?\.json$ ]] && f_lib=1
        [[ "$f" =~ application.*\.ya?ml$ ]] && f_yml=1
      done <<<"$files"
      iss=""; [[ "$head" =~ ^(issue|hotfix|conflict)/([0-9]+)- ]] && iss="${BASH_REMATCH[2]}"
      [ -n "$iss" ] || { [[ "$title" =~ \#([0-9]+) ]] && iss="${BASH_REMATCH[1]}"; }
      ititle="" bg=""
      if [ -n "$iss" ] && [ -e "$TMP/iss-$iss.txt" ]; then
        # = sed -n 's/^ititle=//p' | head -1 · 본문(@@ 다음)의 「## 배경」 절에서 빈 줄 뺀 것 · 없으면 빈 줄 · # 줄 뺀 앞 2줄
        inb=0 inbg=0 donebg=0 fb=0 bgf=""
        while IFS= read -r l || [ -n "$l" ]; do
          if [ "$inb" = 0 ]; then
            [ -n "$ititle" ] || [[ "$l" != ititle=* ]] || ititle="${l#ititle=}"
            [ "$l" = "@@" ] && inb=1; continue
          fi
          if [ "$donebg" = 0 ]; then
            if [ "$inbg" = 0 ]; then [[ "$l" =~ ^##\ *배경 ]] && inbg=1
            elif [[ "$l" == "## "* ]]; then donebg=1
            elif ! [[ "$l" =~ ^[[:space:]]*$ ]]; then bg="$bg${bg:+$'\n'}$l"; fi
          fi
          if [ "$fb" -lt 2 ] && ! [[ "$l" =~ ^[[:space:]]*$ ]] && [[ "$l" != "#"* ]]; then bgf="$bgf${bgf:+$'\n'}$l"; fb=$((fb+1)); fi
        done < "$TMP/iss-$iss.txt"
        [ -n "$bg" ] || bg="$bgf"
      fi
      # 영향 아이콘
      area=""
      [ "$f_doc" = 1 ] && area="$area📄 문서 "
      [ "$f_fe" = 1 ] && area="$area🖥 FE "
      [ "$f_be" = 1 ] && area="$area⚙ BE "
      [ "$f_test" = 1 ] && area="$area🧪 테스트 "
      [ "$f_cfg" = 1 ] && area="$area🔧 스크립트·설정 "
      sum="${area}· 파일 ${nfile}개 +${add} −${del}"
      # 검사
      ck=""; bad=0; warn=0
      case "$mix" in *생략*) ck="➖ 혼입 생략" ;; *통과*) ck="✅ 혼입" ;; *실패*) ck="❌ 혼입"; bad=1 ;; *) ck="❔ 혼입"; warn=1 ;; esac
      case "$sec" in *생략*) ck="$ck ➖ 보안 생략" ;; *실패\ 0건*확인\ 0건*|*통과*확인\ 0건*) ck="$ck ✅ 보안" ;; *실패\ [1-9]*|*보안\ 검사:\ 실패*) ck="$ck ❌ 보안"; bad=1 ;;
        *확인\ [1-9]*) ck="$ck ⚠ 보안"; warn=1 ;; *통과*) ck="$ck ✅ 보안" ;; *) ck="$ck ❔ 보안"; warn=1 ;; esac
      case "$build" in *성공*) ck="$ck ✅ 빌드" ;; *생략*) ck="$ck ➖ 빌드 생략" ;; *실패*) ck="$ck ❌ 빌드"; bad=1 ;; esac
      # 확인할 점 (규칙으로만)
      chk=""
      add_chk() { chk="$chk${chk:+ / }$1"; }
      [ "$demo" = true ] && add_chk "시연용 PR — 승인 · 머지하지 않음"
      [ -n "$hold" ] && { add_chk "⏸ 보류 중: $(printf '%s' "$hold" | sed 's/^릴리스 담당 보류 ([^)]*)//; s/^ — 사유: //; s/ — 자기 PR.*$//')"; warn=1; }
      [ "$draft" = true ] && { add_chk "❌ draft"; bad=1; }
      case "$mg" in CONFLICTING) add_chk "❌ 충돌 — conflict/ 임시 브랜치로"; bad=1 ;; UNKNOWN) add_chk "머지 가능 여부 계산 중(GitHub) — 머지할 때 다시 확인" ;; esac
      case "$sec" in *확인\ [1-9]*) add_chk "⚠ 보안 「확인」 항목 — PR 본문의 판단 확인" ;; esac
      [[ "$head" =~ ^conflict/ ]] && [ -n "$iss" ] && [ -n "${ORIG[$iss]:-}" ] && add_chk "원 PR #${ORIG[$iss]} 은 이 PR 머지로 함께 머지됨"
      if [ "$t" = prod ] && [ "$demo" != true ]; then
        for m in $nums; do
          [ "$m" != "$n" ] && [ "${DEMO[$m]}" != true ] || continue
          git_after_conflict origin/prod "${SHA[$m]}" "$sha" && { add_chk "⚠ PR #$m 이 먼저 머지되면 충돌 — 머지 순서 확인 · 나중 것은 3.7 순서로 다시"; warn=1; }
        done
      fi
      [ "$f_lib" = 1 ] && { add_chk "⚠ 라이브러리 변경"; warn=1; }
      [ "$f_yml" = 1 ] && { add_chk "⚠ 설정 변경"; warn=1; }
      if [ "$f_be" = 1 ]; then
        ep="$(cat "$TMP/diff-$n" 2>/dev/null | grep -E '^\+.*@(Get|Post|Put|Delete|Patch)Mapping' | grep -oE '"[^"]*"' | tr -d '"' | paste -sd, -)"
        [ -z "$ep" ] || { add_chk "⚠ 새 API 주소: $ep — 외부 공개해도 되는지"; warn=1; }
      fi
      if [ "$t" = prod ] && [ -n "$LASTQ" ] && [ "${head#issue/}" != "$head" ]; then
        git cat-file -e "$sha^{commit}" 2>/dev/null || git fetch --quiet origin "refs/pull/$n/head" 2>/dev/null
        if ! git cat-file -e "$sha^{commit}" 2>/dev/null; then add_chk "❔ 최신 검수 포함 여부 확인 못 함 (커밋을 가져오지 못함)"; warn=1
        elif ! git merge-base --is-ancestor "$sha" "$LASTQ" 2>/dev/null; then add_chk "❌ 최신 검수 $LASTQ 에 없음 — 검수 먼저"; bad=1; fi
      fi
      [ -n "$chk" ] || chk="없음 — 검사 통과 · 규칙상 확인할 항목 없음"
      # 의견 (규칙)
      if [ "$demo" = true ]; then op="🔴 보류 (시연용)"; cnt_demo=$((cnt_demo+1))
      elif [ "$bad" = 1 ]; then op="🔴 보류"; cnt_fail=$((cnt_fail+1))
      elif [ "$warn" = 1 ]; then op="🟡 확인 후"; cnt_warn=$((cnt_warn+1))
      else op="🟢 승인 권장"; fi
      ttl="#${iss:-?} ${ititle:-$title}"
      [ -n "$commits" ] || commits="머지 커밋만 — 기준 받기 · 충돌 해결 (이슈 변경은 이미 $t 에 있음)"
      cut1_v bgc "${bg:-(이슈 본문 없음)}" 160; cm="${commits:-(PR 본문에 변경 목록 없음)}"; cut1_v chg "${cm// ¦ / · }" 160
      cell_v c_t "${ititle:-$title}"; cell_v c_sum "$sum"; cell_v c_bg "$bgc"; cell_v c_chg "$chg"; cell_v c_chk "$chk"
       links="${iss:+https://github.com/$REPO/issues/$iss · }$url (PR #$n · HEAD $sha)"
      {
        echo "| $ico 이슈 #${iss:-?} | $c_t | 검사 | 의견 |"
        echo "|:-:|---|---|:-:|"
        echo "| ↳ 요약 | $c_sum | $ck | $op |"
        echo "| ↳ 작업자 | 👤 $author · $date 작성 | | |"
        echo "| ↳ 배경 | $c_bg | | |"
        echo "| ↳ 변경 | $c_chg | | |"
        echo "| ↳ 확인 | $c_chk | | |"
        echo "| ↳ 링크 | $links | | |"
        echo
      } >> "$TMP/md"
      # 선택 창 카드 (모든 선택지에 같은 카드)
      # 변경: 커밋 앞 4개 · 34자 (= sed 's/ ¦ /\n/g' | head -4 | cut1 34 · 빈 줄 뺌)
      chgc=""; rest="$commits"; k=0
      while [ "$k" -lt 4 ]; do
        k=$((k+1))
        if [[ "$rest" == *" ¦ "* ]]; then l="${rest%%" ¦ "*}"; rest="${rest#*" ¦ "}"; else l="$rest"; rest=""; k=4; fi
        cut1_v l "$l" 34; [ -n "$l" ] && chgc="$chgc${chgc:+$'\n'          }$l"
      done
      [ -n "$chgc" ] || chgc="(없음)"
      # 확인: " / " 로 나눠 34자 줄바꿈
      chkc=""; rest="$chk"
      while [ -n "$rest" ]; do
        if [[ "$rest" == *" / "* ]]; then l="${rest%%" / "*}"; rest="${rest#*" / "}"; else l="$rest"; rest=""; fi
        [ -n "$l" ] && { wrapc_v l 34 "$l"; chkc="$chkc${chkc:+$'\n'          }$l"; }
      done
      first1_v bgl "${bg:-(이슈 본문 없음)}"; wrapc_v bgl 34 "$bgl"
       card="$ico 이슈 #${iss:-?} · ${ititle:-$title}"$'\n\n'"↳ 요약   $sum"$'\n'"↳ 검사   $ck"$'\n'"↳ 의견   $op"$'\n'"↳ 작업자 👤 $author · $date"$'\n'"↳ 배경   $bgl"$'\n'"↳ 변경   $chgc"$'\n'"↳ 확인   $chkc"$'\n'"↳ 링크   ${iss:+https://github.com/$REPO/issues/$iss}"$'\n'"          $url"$'\n'"↳ 승인 대상 $t · PR #$n · HEAD $sha"
      card="${card//\`/}"   # 코드 표시(`)는 선택 창에서 간격을 깨므로 뺀다
      jesc_v c "$card"
      case "$op" in "🟢"*) key=1 ;; "🟡"*) key=2 ;; "🔴 보류 (시연용)") key=4 ;; *) key=3 ;; esac
      sp="\"${t}_${iss:-pr$n}\":{\"type\":\"string\",\"title\":\"$(jesc "$t · #${iss:-?} ${ititle:-$title}")\",\"description\":\"$c\",\"enum\":[\"승인 · 머지\",\"취소\",\"보류\",\"건너뜀\"]},\"${t}_${iss:-pr$n}_reason\":{\"type\":\"string\",\"title\":\"#$n 사유\",\"description\":\"취소 · 보류는 필수 · 승인은 선택\"}"
      printf '%s\t%05d\t%s\t%s\n' "$key" "$n" "$sp" "${t}_${iss:-pr$n}" >> "$TMP/s-$t"
      q="{\"question\":\"$(jesc "$ico $t · 이슈 #${iss:-?} · ${ititle:-$title} (사유는 메모)")\",\"header\":\"$t · #${iss:-?}\",\"multiSelect\":false,\"options\":[{\"label\":\"✅ 승인 · 머지\",\"description\":\"$(jesc "$op")\",\"preview\":\"$c\"},{\"label\":\"❌ 취소\",\"description\":\"PR 닫기 · 사유는 메모\",\"preview\":\"$c\"},{\"label\":\"⏸ 보류\",\"description\":\"열어 둠 · 사유는 메모\",\"preview\":\"$c\"}]}"
      printf '%s\t%05d\t%s\n' "$key" "$n" "$q" >> "$TMP/q-$t"
      if [ "$DIALOG" = 1 ] && [ "$DFMT" = codex ]; then
        [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "PR #$n: 브리핑할 전체 HEAD SHA 없음"
        codex_options='{"label":"취소","description":"PR을 닫습니다. 사유가 필요합니다."},{"label":"보류","description":"PR을 열어 둡니다. 사유가 필요합니다."},{"label":"건너뜀","description":"이 PR에는 아무 작업도 하지 않습니다."}'
        if [ "$demo" != true ] && [ "$bad" != 1 ]; then
          codex_options="{\"label\":\"승인 · 머지\",\"description\":\"$(jesc "$op") · 선택한 PR만 승인하고 머지합니다.\"},$codex_options"
        fi
        printf '%s\t%05d\t{"id":"%s_pr_%s","header":"%s #%s","question":"%s","options":[%s]}\n' \
          "$key" "$n" "$t" "$n" "$t" "$n" "$c" "$codex_options" >> "$TMP/codex-$t"
      fi
    done
    if [ -s "$TMP/q-$t" ]; then
      sort -t$'\t' -k1,1n -k2,2n "$TMP/q-$t" | cut -f3- | while IFS= read -r q; do
        qs="$qs${qs:+,}$q"; nq=$((nq+1))
        if [ "$nq" = 4 ]; then echo "{\"questions\":[$qs]}" >> "$TMP/dlg"; qs=""; nq=0; fi
      done
      # while 이 subshell 이라 남은 것은 다시 계산
      tot="$(wc -l < "$TMP/q-$t")"; rest=$(( tot % 4 ))
      [ "$rest" = 0 ] || { qs="$(sort -t$'\t' -k1,1n -k2,2n "$TMP/q-$t" | cut -f3- | tail -n "$rest" | paste -sd, -)"; echo "{\"questions\":[$qs]}" >> "$TMP/dlg"; }
    fi
    if [ -s "$TMP/codex-$t" ]; then
      sort -t$'\t' -k1,1n -k2,2n "$TMP/codex-$t" | cut -f3- | awk '
        { q = q (n ? "," : "") $0; if (++n == 3) { print "{\"questions\":[" q "]}"; n=0; q="" } }
        END { if (n) print "{\"questions\":[" q "]}" }
      ' >> "$TMP/dlg-codex" || die "Codex 선택창 생성 실패"
    fi
    if [ -s "$TMP/s-$t" ]; then   # requestedSchema 형식 — 대상 하나 = 창 하나
      props="$(sort -t$'\t' -k1,1n -k2,2n "$TMP/s-$t" | cut -f3 | paste -sd, -)"
      req="$(sort -t$'\t' -k1,1n -k2,2n "$TMP/s-$t" | cut -f4 | sed 's/.*/"&"/' | paste -sd, -)"
      echo "{\"message\":\"$(jesc "$ico $t · ${n_t}건 — 이슈마다 승인 · 머지 / 취소 / 보류 / 건너뜀을 고르고 사유를 적으세요")\",\"requestedSchema\":{\"type\":\"object\",\"properties\":{$props},\"required\":[$req]}}" >> "$TMP/dlg-schema"
    fi
  done
  if [ "$DIALOG" = 1 ]; then
    case "$DFMT" in
      codex) cat "$TMP/dlg-codex" ;;
      schema) cat "$TMP/dlg-schema" ;;
      *) cat "$TMP/dlg" ;;
    esac
    exit $?
  fi
  echo "## 📋 PR 브리핑 · $(date '+%Y-%m-%d %H:%M')"
  echo "> $summary_t · 검사 실패·보류 $cnt_fail · 확인 필요 $cnt_warn · 시연용 $cnt_demo · 승인 권장 $((cnt_all-cnt_fail-cnt_warn-cnt_demo))"
  # 참고 한 줄 (#165) — prod 머지 · PROD 태그 없음 (해당 있을 때만 · 릴리스를 권하지 않음)
  case " ${TGTS[*]} " in *" prod "*)
    UT="$(gh_prod_untagged)"
    [ -z "$UT" ] || echo "> ℹ 참고 — prod 머지 · PROD 태그 없음: $UT (운영 범위는 릴리스 담당이 지정 · 지침 3.10)" ;;
  esac
  echo
  cat "$TMP/md"
  exit 0
fi

# ---- approve · reject · hold ----
[ "${#NUMS[@]}" -gt 0 ] || die "이슈 번호를 적으세요 — review.sh $CMD <qa|prod> <이슈 번호…>"
NOW="$(date '+%Y-%m-%d %H:%M')"; WHY="${REASON:+ — 사유: $REASON}"
issof() { local i; i="$(printf '%s' "$1" | sed -nE 's#^(issue|hotfix|conflict)/([0-9]+)-.*#\2#p')"
          [ -n "$i" ] || i="$(printf '%s' "$2" | grep -oE '#[0-9]+' | head -1 | tr -d '#')"; printf '%s' "$i"; }
fail=0
# 이슈 번호 → 그 대상(qa · prod)의 열린 PR. 사람은 PR 번호를 몰라도 된다
need_t=0; for x in "${NUMS[@]}"; do case "$x" in pr:*) ;; *) need_t=1 ;; esac; done
[ "$need_t" = 0 ] || [ "${#TGTS[@]}" = 1 ] || die "대상을 하나 적으세요 — review.sh $CMD <qa|prod> <이슈 번호…>"
PRS=()
for x in "${NUMS[@]}"; do
  case "$x" in pr:*) PRS+=("${x#pr:}"); continue ;; esac
  hits="$(gh_ pr list --base "${TGTS[0]}" --state open --limit 100 --json number,headRefName \
    --jq ".[] | select(.headRefName | test(\"^(issue|hotfix|conflict)/$x-\")) | \"\(.number) \(.headRefName)\"")"
  [ -n "$hits" ] || { echo "#$x → ${TGTS[0]}: 열린 PR 없음 — 건너뜀" >&2; fail=1; continue; }
  c="$(printf '%s\n' "$hits" | grep ' conflict/')"; [ -z "$c" ] || hits="$c"   # 충돌 해결 PR 이 원래 PR 을 대신한다
  [ "$(printf '%s\n' "$hits" | grep -c .)" = 1 ] || { echo "#$x → ${TGTS[0]}: 열린 PR 이 여럿 — 멈춤, 어느 것인지 확인: $(printf '%s\n' "$hits" | sed 's/^/PR #/' | paste -sd, -)" >&2; fail=1; continue; }
  PRS+=("${hits%% *}")
done
for n in "${PRS[@]}"; do
  info="$(gh_ pr view "$n" --json state,baseRefName,author,headRefName,headRefOid,title,labels --jq '[.state,.baseRefName,.author.login,.headRefName,.headRefOid,([.labels[].name] | index("시연용") != null | tostring),.title]|@tsv')" \
    || { echo "PR #$n: 읽지 못함" >&2; fail=1; continue; }
  IFS=$'\t' read -r st base author hr sha demo title <<<"$info"
  if [ "$CMD" = approve ] && { [ "$st" != OPEN ] || [ "$base" != "${TGTS[0]}" ] || [ "$sha" != "$EXPECTED_HEAD" ]; }; then
    echo "PR #$n: 브리핑의 PR 상태·대상 브랜치·HEAD와 다릅니다 — 승인하지 않음 (다시 브리핑)" >&2; fail=1; continue
  fi
  [ "$st" = OPEN ] || { echo "PR #$n: 열려 있지 않음($st) — 건너뜀" >&2; fail=1; continue; }
  case "$base" in qa|prod) ;; *) echo "PR #$n: 대상이 $base — 승인 대상(qa · prod)이 아님, 건너뜀" >&2; fail=1; continue ;; esac
  iss="$(issof "$hr" "$title")"
  # 시연용 PR 은 선택 창에서 승인을 골라도 승인 · 머지하지 않는다 (지침 3.10) — 취소 · 보류는 그대로
  if [ "$CMD" = approve ] && [ "$demo" = true ]; then
    echo "#${iss:-?} → $base (PR #$n): 시연용 라벨 PR — 승인 · 머지하지 않음. 정말 반영하려면 사람이 시연용 라벨을 뗀 뒤 다시 브리핑 (지침 3.10)" >&2; fail=1; continue
  fi
  # 소스 브랜치를 지우는 머지면 작업 폴더 확인 (#100) — conflict/ 체크아웃 · 미커밋 변경이면 승인 전에 멈춤
  DEL=(); WTG=0; IB=""
  if [ "$CMD" = approve ] && [ "$MERGE" = 1 ]; then
    case "$hr" in conflict/*) DEL=(--delete-branch) ;; issue/*) [ "$base" = prod ] && DEL=(--delete-branch) ;; esac
  fi
  if [ "${#DEL[@]}" -gt 0 ]; then
    WTG=1; case "$hr" in conflict/*) IB="$(git for-each-ref --format='%(refname:short)' "refs/remotes/origin/issue/${iss:-x}-*" 2>/dev/null | sed 's#^origin/##')"
                                     [ "$(printf '%s' "$IB" | grep -c .)" = 1 ] || IB="" ;; esac
    gh_wt_guard "$([ "$DRY" = 1 ] && echo plan || echo check)" "$hr" "$IB" \
      || { echo "#${iss:-?} → $base (PR #$n): 작업 폴더 확인 — 머지하지 않고 멈춤 (위 안내대로 정리 후 다시)" >&2; fail=1; continue; }
  fi
  if [ "$DRY" = 1 ]; then echo "[--dry-run] #${iss:-?} → $base (PR #$n) · $title · $(case "$CMD" in approve) echo "승인$([ "$MERGE" = 1 ] && echo ' · 머지')" ;; reject) echo 취소 ;; hold) echo 보류 ;; esac)$WHY"; continue; fi
  if [ "$CMD" = reject ]; then
    # 리뷰 의견 칸(Request changes)에 사유 → 닫기. 자기 PR 은 GitHub 이 리뷰를 막아 닫기 댓글로
    if [ "$author" != "$ME" ]; then
      gh_ pr review "$n" --request-changes --body "릴리스 담당 취소 ($NOW)$WHY" >/dev/null || echo "주의: PR #$n 리뷰 의견 실패 — 닫기 댓글로 남김" >&2
      gh_ pr close "$n" >/dev/null || { echo "#${iss:-?} → $base (PR #$n): 닫기 실패" >&2; fail=1; continue; }
    else
      gh_ pr close "$n" --comment "릴리스 담당 취소 ($ME · $NOW)$WHY — 자기 PR 이라 리뷰 의견 대신 댓글" >/dev/null || { echo "#${iss:-?} → $base (PR #$n): 닫기 실패" >&2; fail=1; continue; }
    fi
    [ -z "$iss" ] || gh_ issue comment "$iss" --body "#$iss → $base 취소 (PR #$n · $hr) — 릴리스 담당$WHY" >/dev/null || echo "주의: #$iss 댓글 실패" >&2
    echo "#${iss:-?} → $base (PR #$n): 취소 (닫음) → $base$WHY"; continue
  fi
  if [ "$CMD" = hold ]; then
    # 리뷰 의견 칸(Comment 리뷰)에 사유. 자기 PR 은 리뷰를 막으므로 댓글
    if [ "$author" != "$ME" ]; then
      gh_ pr review "$n" --comment --body "릴리스 담당 보류 ($NOW)$WHY" >/dev/null || { echo "#${iss:-?} → $base (PR #$n): 리뷰 의견 실패" >&2; fail=1; continue; }
    else
      gh_ pr comment "$n" --body "릴리스 담당 보류 ($ME · $NOW)$WHY — 자기 PR 이라 리뷰 의견 대신 댓글" >/dev/null || { echo "#${iss:-?} → $base (PR #$n): 댓글 실패" >&2; fail=1; continue; }
    fi
    echo "#${iss:-?} → $base (PR #$n): 보류 (열어 둠) → $base$WHY"; continue
  fi
  if [ "$author" = "$ME" ]; then
    echo "#${iss:-?} → $base (PR #$n): 자기 PR 은 GitHub 이 승인을 막음 → 댓글로 승인 기록"
    gh_ pr comment "$n" --body "릴리스 담당 승인 ($ME · $NOW)$WHY — 자기 PR 이라 리뷰 승인 대신 기록 · HEAD $EXPECTED_HEAD" >/dev/null \
      || { echo "#${iss:-?} → $base (PR #$n): 승인 기록 실패" >&2; fail=1; continue; }
  else
    repo="$(gh_repo)" || die "origin 주소를 읽지 못했습니다"
    gh_ api "repos/$repo/pulls/$n/reviews" -f event=APPROVE -f "commit_id=$EXPECTED_HEAD" -f "body=릴리스 담당 승인 ($NOW)$WHY" >/dev/null \
      || { echo "#${iss:-?} → $base (PR #$n): 승인 실패 (권한 확인)" >&2; fail=1; continue; }
    echo "#${iss:-?} → $base (PR #$n): 승인 완료 → $base"
  fi
  if [ "$MERGE" = 1 ]; then
    # 승인 뒤에 다시 읽는다 — 승인 전 상태로 판단하지 않음 · 확인한 커밋(sha)이 그대로일 때만
    mg="" now=""
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      IFS=$'\t' read -r mg now <<<"$(gh_ pr view "$n" --json mergeable,headRefOid --jq '[.mergeable,.headRefOid]|@tsv')"
      [ "$mg" = UNKNOWN ] || [ -z "$mg" ] || break; sleep 2
    done
    [ "$now" = "$sha" ] || { echo "#${iss:-?} → $base (PR #$n): 승인 뒤 새 커밋이 들어옴 — 머지하지 않음 (다시 브리핑)" >&2; fail=1; continue; }
    [ "$mg" = MERGEABLE ] || { echo "#${iss:-?} → $base (PR #$n): 머지할 수 없는 상태($mg) — 보고하고 멈춤 (충돌이면 conflict/ 임시 브랜치로)" >&2; fail=1; continue; }
    [ "$WTG" = 0 ] || gh_wt_guard apply "$hr" "$IB" \
      || { echo "#${iss:-?} → $base (PR #$n): 작업 폴더 확인 — 머지하지 않고 멈춤 (위 안내대로 정리 후 다시)" >&2; fail=1; continue; }
    gh_ pr merge "$n" --merge --match-head-commit "$EXPECTED_HEAD" "${DEL[@]}" >/dev/null 2>"$TMP/merge.err" \
      || { cat "$TMP/merge.err" >&2; echo "#${iss:-?} → $base (PR #$n): 머지 실패 — 보고하고 멈춤" >&2; fail=1; continue; }
    [ -z "$iss" ] || gh_ issue comment "$iss" --body "#$iss → $base 머지 (PR #$n · $hr) — 릴리스 담당 승인 ($ME · $NOW)$WHY$([ "$base" = prod ] && echo ' · 다음: 운영 릴리스(release.sh PROD)')" >/dev/null \
      || echo "주의: #$iss 댓글 실패" >&2
    echo "#${iss:-?} → $base (PR #$n): 머지 완료 → $base$([ "${#DEL[@]}" -gt 0 ] && echo " · 소스 브랜치 $hr 삭제")"
  fi
done
exit "$fail"
