#!/usr/bin/env bash
set -o pipefail

FILE="$(cd "$(dirname "$0")/.." && pwd)/meruru"
TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  PASS: %s\n' "$1"; }
ng() { fail=$((fail + 1)); printf '  FAIL: %s\n' "$1" >&2; }

extract_fn() {
  awk -v fn="$1" '
    $0 ~ "^" fn "\\(\\) \\{" { p = 1 }
    p { print }
    p && $0 == "}" { exit }
  ' "$FILE"
}

echo '=== 1. Syntax & static checks ==='
bash -n "$FILE" && ok 'bash -n meruru' || ng 'bash -n meruru'
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S error "$FILE" && ok 'shellcheck -S error meruru' || ng 'shellcheck -S error meruru'
fi
grep -q -- '--environ' "$FILE" && ng 'Caddy --environ removed' || ok 'Caddy --environ removed'

echo '=== 2. Load extracted helpers ==='
MERURU_HOME="$TMPD/home"
CONF="$MERURU_HOME/conf"
META="$MERURU_HOME/meta"
MAIN="$MERURU_HOME/config.json"
SERVICE="$TMPD/meruru.service"
MERURU_BIN="$TMPD/fake-sing-box"
mkdir -p "$CONF" "$META"

# shellcheck disable=SC1090
source <(
  grep -E '^(die|port|valid_index|json)\(\)' "$FILE"
  for fn in \
    public_address_valid \
    verify_release_sha256 \
    jq_atomic \
    sni_reset_cache_flags \
    sni_normalize_host \
    sni_ip_in_prefixes \
    sni_ipv6_expand \
    sni_ipv6_ranges_valid \
    sni_ipv6_in_prefixes \
    sni_cdn_ranges_valid \
    sni_domain_sane \
    sni_redirect_summary \
    sni_cn_list_valid \
    sni_cn_reachability \
    sni_history_ensure \
    sni_history_record \
    sni_recommended_rows \
    sni_archive_summary \
    strip_hy2_hopping_query \
    parse_standard_landing_uri \
    uri_add_query \
    check_node_pair \
    node_link \
    export_all_links \
    guard_environment_safe \
    can_exit_recovery \
    backup_manage \
    guard_verify \
    caddy_self_domain; do
    extract_fn "$fn"
  done
)
RED=''; GRN=''; YEL=''; CYA=''; OFF=''; BOLD=''; DIM=''
ui_title() { :; }; ui_rule() { :; }; ui_item() { :; }

echo '=== 3. IPv4 / IPv6 & CIDR checks ==='
public_address_valid 1.1.1.1 && ok 'public_address_valid 1.1.1.1' || ng 'public_address_valid 1.1.1.1'
public_address_valid 10.0.0.1 && ng 'public_address_valid 10.0.0.1' || ok 'public_address_valid rejects 10.0.0.1'
public_address_valid 2001:4860:4860::8888 && ok 'public_address_valid IPv6' || ng 'public_address_valid IPv6'
public_address_valid fe80::1 && ng 'public_address_valid fe80::1' || ok 'public_address_valid rejects fe80::1'

exp1=$(sni_ipv6_expand '2001:0db8::1')
exp2=$(sni_ipv6_expand '[2001:DB8:0:0::1]')
[ "$exp1" = "20010db8000000000000000000000001" ] && [ "$exp1" = "$exp2" ] \
  && ok 'sni_ipv6_expand normalizes equivalents' || ng "sni_ipv6_expand got $exp1 vs $exp2"
sni_ipv6_expand '2001:::1' >/dev/null 2>&1 && ng 'sni_ipv6_expand rejects :::' || ok 'sni_ipv6_expand rejects :::'

cat >"$TMPD/cf6.txt" <<'EOF'
2400:cb00::/32
2606:4700::/32
2a06:98c0::/29
EOF
sni_ipv6_ranges_valid "$TMPD/cf6.txt" && ok 'sni_ipv6_ranges_valid' || ng 'sni_ipv6_ranges_valid'
sni_ipv6_in_prefixes '2606:4700:4700::1111' "$TMPD/cf6.txt" && ok 'CF v6 match /32' || ng 'CF v6 match /32'
sni_ipv6_in_prefixes '2a06:98c7::1' "$TMPD/cf6.txt" && ok 'CF v6 match /29 edge' || ng 'CF v6 match /29 edge'
sni_ipv6_in_prefixes '2a06:98c8::1' "$TMPD/cf6.txt" && ng 'CF v6 false match outside /29' || ok 'CF v6 excludes outside /29'
sni_ipv6_in_prefixes '2001:4860:4860::8888' "$TMPD/cf6.txt" && ng 'CF v6 false match Google DNS' || ok 'CF v6 excludes Google DNS'

printf '173.245.48.0/20\r\n%.0s' {1..11} >"$TMPD/cf4.txt"
printf '\r\n\n' >>"$TMPD/cf4.txt"
sni_cdn_ranges_valid "$TMPD/cf4.txt" && ok 'sni_cdn_ranges_valid CRLF+blank' || ng 'sni_cdn_ranges_valid CRLF+blank'

cat >"$TMPD/v4p.txt" <<'EOF'
10.0.0.0/8
172.16.0.0/12
192.168.1.5/32
EOF
sni_ip_in_prefixes '10.255.0.1' "$TMPD/v4p.txt" && ok 'sni_ip_in_prefixes /8 match' || ng 'sni_ip_in_prefixes /8 match'
sni_ip_in_prefixes '172.31.255.254' "$TMPD/v4p.txt" && ok 'sni_ip_in_prefixes /12 edge match' || ng 'sni_ip_in_prefixes /12 edge match'
sni_ip_in_prefixes '172.32.0.1' "$TMPD/v4p.txt" && ng 'sni_ip_in_prefixes false /12' || ok 'sni_ip_in_prefixes rejects outside /12'
sni_ip_in_prefixes '192.168.1.5' "$TMPD/v4p.txt" && ok 'sni_ip_in_prefixes /32 match' || ng 'sni_ip_in_prefixes /32 match'
sni_ip_in_prefixes '192.168.1.6' "$TMPD/v4p.txt" && ng 'sni_ip_in_prefixes false /32' || ok 'sni_ip_in_prefixes rejects outside /32'
printf '0.0.0.0/0\n' >"$TMPD/v4all.txt"
sni_ip_in_prefixes '203.0.113.9' "$TMPD/v4all.txt" && ok 'sni_ip_in_prefixes /0 match' || ng 'sni_ip_in_prefixes /0 match'

echo '=== 3b. jq_atomic & sni_normalize_host & CN awk ==='
printf '{"a":1}\n' >"$TMPD/ja.json"
jq_atomic "$TMPD/ja.json" '.a=2' && [ "$(jq -r .a "$TMPD/ja.json")" = 2 ] && ok 'jq_atomic updates file' || ng 'jq_atomic failed'
jq_atomic "$TMPD/ja.json" 'invalid(((' 2>/dev/null && ng 'jq_atomic should fail invalid expr' || { [ ! -e "$TMPD/ja.json.tmp" ] && ok 'jq_atomic cleans .tmp on failure' || ng 'jq_atomic leaked .tmp'; }
h1=$(sni_normalize_host ' https://SUB.Example.EDU:8443/path?x=1#f ')
[ "$h1" = 'sub.example.edu' ] && ok 'sni_normalize_host normalizes URL' || ng "sni_normalize_host got [$h1]"
sni_normalize_host 'not-a-domain' >/dev/null 2>&1 && ng 'sni_normalize_host accepts single label' || ok 'sni_normalize_host rejects single label'

{
  printf 'blocked.example.com\r\n'
  for i in $(seq 1 1005); do printf 'site%d.example.org\r\n' "$i"; done
} >"$MERURU_HOME/cn-blocked-domains.txt"
sni_reset_cache_flags
rc=0; sni_cn_reachability 'sub.blocked.example.com' || rc=$?
[ "$rc" = 1 ] && ! grep -q $'\r' "$MERURU_HOME/cn-blocked-domains.txt" && ok 'sni_cn_reachability awk matches CRLF-normalized parent' || ng "sni_cn_reachability rc=$rc"
rc=0; sni_cn_reachability 'clean.example.net' || rc=$?
[ "$rc" = 0 ] && ok 'sni_cn_reachability allows clean domain' || ng "sni_cn_reachability clean rc=$rc"

echo '=== 4. SHA256 release verification ==='
printf 'hello-meruru\n' >"$TMPD/asset.bin"
good_sha=$(sha256sum "$TMPD/asset.bin" | awk '{print $1}')
verify_release_sha256 "$TMPD/asset.bin" "sha256:$good_sha" 'test' && ok 'verify_release_sha256 matches' || ng 'verify_release_sha256 matches'
verify_release_sha256 "$TMPD/asset.bin" '0000000000000000000000000000000000000000000000000000000000000000' 'test' 2>/dev/null \
  && ng 'verify_release_sha256 accepts bad hash' || ok 'verify_release_sha256 rejects bad hash'
verify_release_sha256 "$TMPD/asset.bin" '' 'test' 2>/dev/null \
  && ng 'verify_release_sha256 accepts empty' || ok 'verify_release_sha256 rejects empty'

echo '=== 5. SNI filters, history self-heal & archive summary ==='
for d in www.essex.ac.uk www.sussex.ac.uk sloan.mit.edu www.bethel.edu www.downloads.org; do
  sni_domain_sane "$d" && ok "sni_domain_sane keeps $d" || ng "sni_domain_sane rejects $d"
done
for d in casino.example.com www.bet365.com ads.example.com foo.duckdns.org a.github.io; do
  sni_domain_sane "$d" && ng "sni_domain_sane misses $d" || ok "sni_domain_sane blocks $d"
done

# Real jq test on sni_history_ensure + sni_history_record + sni_recommended_rows
printf '{broken-json' >"$MERURU_HOME/sni-history.json"
sni_history_ensure 2>/dev/null && [ "$(jq -r 'type' "$MERURU_HOME/sni-history.json")" = object ] \
  && ok 'sni_history_ensure recovers corrupt JSON' || ng 'sni_history_ensure failed'
sni_reset_cache_flags
SNI_LAST_RTT=12.5; SNI_LAST_TLS_MS=30.2; SNI_LAST_CHAIN=3; SNI_LAST_REDIRECT=
sni_history_record 'a.edu' 'institution' 0 'ok' && [ "$(jq -r '."a.edu".passes' "$MERURU_HOME/sni-history.json")" = 1 ] \
  && ok 'sni_history_record writes real JSON' || ng 'sni_history_record failed'
printf 'a.edu\t冷门可信\tinstitution\ttest\t2001:4860:4860::8888\t12.5\t2026-12-25T00:00:00Z\n' >"$MERURU_HOME/sni-candidates.tsv"
rec=$(sni_recommended_rows | awk -F'\t' 'NR==1{print $1}')
[ "$rec" = 'a.edu' ] && ok 'sni_recommended_rows handles IPv6 candidate' || ng "sni_recommended_rows got [$rec]"

# Hot pool has zero unsupported brands & zero duplicates
pool_dups=$(awk '/^  cat >"\$pool" <<'\''EOF'\''/{f=1;next} /^EOF$/ && f{exit} f{print $1}' FS=$'\t' "$FILE" | sort | uniq -d)
[ -z "$pool_dups" ] && ok 'hot pool has no duplicates' || ng "hot pool duplicates: $pool_dups"

SNI_ARCHIVE="$TMPD/scan.tsv"
cat >"$SNI_ARCHIVE" <<'EOF'
time	source	domain	result	detail
t	institution	a.edu	pass	  通过：a.edu
t	institution	b.edu	reject	  TCP RTT 中位数 88 ms，超过阈值 30 ms，已提前淘汰
t	institution	c.edu	reject	  第三方 CDN DNS 特征：x.edgekey.net
t	institution	d.edu	cached	recent failure
EOF
sum_out=$(sni_archive_summary)
[[ "$sum_out" == *"通过=1"* && "$sum_out" == *"RTT超时=1"* && "$sum_out" == *"CDN或归属未过=1"* && "$sum_out" == *"缓存跳过=1"* ]] \
  && ok 'sni_archive_summary counts accurately' || ng "sni_archive_summary got: $sum_out"

echo '=== 6. Landing URI parsing ==='
LANDING_SCHEME=; VLESS_AUTH=; VLESS_HOST=; VLESS_PORT=; VLESS_SUFFIX=; LANDING_HY2_RANGE=
parse_standard_landing_uri 'trojan://p@ss@example.com:8443?security=tls#tag' \
  && [ "$VLESS_AUTH" = 'p@ss' ] && [ "$VLESS_HOST" = 'example.com' ] && [ "$VLESS_PORT" = '8443' ] \
  && ok 'parse_standard_landing_uri supports @ in password' || ng 'parse_standard_landing_uri @ failed'

echo '=== 7. Guard environment safety with real jq ==='
cat >"$MAIN" <<'EOF'
{
  "outbounds": [{"type":"direct","tag":"direct"}],
  "route": {"rules": [{"ip_is_private":true,"outbound":"direct"}]}
}
EOF
guard_environment_safe && ok 'guard_environment_safe accepts default MAIN' || ng 'guard_environment_safe rejects default MAIN'

cat >"$MAIN" <<'EOF'
{
  "outbounds": [{"type":"direct","tag":"direct"}],
  "route": {"rules": [
    {"ip_is_private":true,"outbound":"direct"},
    {"inbound":["user-in"],"outbound":"direct"}
  ]}
}
EOF
guard_environment_safe && ok 'guard_environment_safe accepts non-guard inbound rule' || ng 'guard_environment_safe rejects safe custom rule'

cat >"$MAIN" <<'EOF'
{
  "outbounds": [{"type":"direct","tag":"direct"}],
  "route": {"rules": [
    {"domain_suffix":["example.com"],"outbound":"direct"}
  ]}
}
EOF
guard_environment_safe 2>/dev/null && ng 'guard_environment_safe allowed unscoped rule' || ok 'guard_environment_safe rejects unscoped rule'

cat >"$MAIN" <<'EOF'
{
  "outbounds": [{"type":"direct","tag":"direct"}],
  "route": {"rules": [
    {"inbound":["n1-sni-guard"],"outbound":"direct"}
  ]}
}
EOF
guard_environment_safe 2>/dev/null && ng 'guard_environment_safe allowed guard-matching rule' || ok 'guard_environment_safe rejects guard-matching rule'

echo '=== 8. Node pair check with real jq (including SNI guard) ==='
cat >"$CONF/n1.json" <<'EOF'
{
  "inbounds": [
    {"type":"vless","tag":"n1","listen":"::","listen_port":24443,"users":[{"uuid":"u1","flow":"xtls-rprx-vision"}],"tls":{"enabled":true,"server_name":"a.edu","reality":{"enabled":true,"handshake":{"server":"127.0.0.1","server_port":24444},"private_key":"pk","short_id":["ab12"]}}},
    {"type":"direct","tag":"n1-sni-guard","listen":"127.0.0.1","listen_port":24444,"network":"tcp","override_address":"192.0.2.1","override_port":1}
  ],
  "route": {"rules": [
    {"inbound":["n1-sni-guard"],"action":"sniff","sniffer":["tls"],"timeout":"3s"},
    {"inbound":["n1-sni-guard"],"domain":["a.edu"],"action":"route","outbound":"direct","override_address":"a.edu","override_port":443},
    {"inbound":["n1-sni-guard"],"action":"reject"}
  ]}
}
EOF
cat >"$META/n1.meta" <<'EOF'
{"name":"n1","type":"vless","port":24443,"uuid":"u1","domain":"a.edu","pbk":"pub","sid":"ab12","guard_port":24444,"guard_target_port":443}
EOF
check_node_pair n1 && ok 'check_node_pair validates guarded vless node' || ng 'check_node_pair failed valid guarded node'

echo '=== 9. Recovery gate & backup pruning ==='
printf '#!/usr/bin/env bash\nexit 0\n' >"$MERURU_BIN"; chmod +x "$MERURU_BIN"
can_exit_recovery && ng 'can_exit_recovery blocks missing SERVICE' || ok 'can_exit_recovery blocks missing SERVICE'
touch "$SERVICE"
can_exit_recovery && ok 'can_exit_recovery allows complete valid state' || ng 'can_exit_recovery allows complete valid state'

for i in 1 2 3 4 5; do
  mkdir -p "$MERURU_HOME/.delete-backup.0$i"
  touch -t "20261225100$i" "$MERURU_HOME/.delete-backup.0$i"
done
mkdir -p "$MERURU_HOME/.quarantine.01"
printf '1\n' | backup_manage >/dev/null
[ "$(find "$MERURU_HOME" -maxdepth 1 -type d -name '.delete-backup.*' | wc -l)" -eq 3 ] \
  && [ "$(find "$MERURU_HOME" -maxdepth 1 -type d -name '.quarantine.*' | wc -l)" -eq 1 ] \
  && ok 'backup_manage prunes to newest 3 and keeps quarantine' || ng 'backup_manage failed'

echo '=== 10. ss -H -lntup column layout check (when ss exists) ==='
if command -v ss >/dev/null 2>&1; then
  # Verify local address column is $5 when both -t and -u are used.
  grep -Fq 'awk '\''{print "  " $1, $5, $7}'\''' "$FILE" && ok 'system_doctor uses ss $5 column' || ng 'system_doctor ss column wrong'
  sample_col=$(ss -H -lntu 2>/dev/null | awk 'NR==1{print $5}')
  if [ -n "$sample_col" ]; then
    [[ "$sample_col" = *:* ]] && ok "ss -H -lntu col 5 is address ($sample_col)" || ng "ss -H -lntu col 5 unexpected ($sample_col)"
  fi
fi

echo '=== 11. RIPEstat ASN string check with real jq ==='
ripe_mock='{"data":{"asns":["394161"],"prefix":"23.0.0.0/8"}}'
jq -e '.data.asns | type=="array" and length==1 and ((.[0]|type=="string") or (.[0]|type=="number"))' <<<"$ripe_mock" >/dev/null \
  && jq -e --arg a "394161" '(.data.asns[0]|tostring)==$a' <<<"$ripe_mock" >/dev/null \
  && ok 'RIPEstat string ASN check passes' || ng 'RIPEstat string ASN check failed'

echo '=== 12. runtime_menu numbering contiguous (1..14, recovery 15..16) ==='
rm_items=$(awk '/^runtime_menu\(\) \{/{f=1;next} f && /^    ui_rule;/{exit} f && /ui_item [0-9]+ /{if(match($0,/ui_item ([0-9]+)/,m)) print m[1]}' "$FILE" | tr '\n' ' ' | sed 's/ $//')
[ "$rm_items" = "1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16" ] \
  && ok "runtime_menu items contiguous ($rm_items)" || ng "runtime_menu items not contiguous ($rm_items)"

echo '=== 13. node_link accuracy checks with real jq ==='
DEFAULT_FP=safari
jq -n '{name:"ss1",type:"shadowsocks",port:20001,password:"Ab+/Cd=="}' >"$META/ss1.meta"
l_ss=$(node_link ss1 1.2.3.4)
[ "$l_ss" = 'ss://2022-blake3-aes-128-gcm:Ab%2B%2FCd%3D%3D@1.2.3.4:20001#ss1' ] && ok 'SS-2022 SIP022 link' || ng "SS-2022 link got [$l_ss]"

jq -n '{name:"vl1",type:"vless",port:20002,uuid:"11111111-1111-4111-8111-111111111111",domain:"a.edu",pbk:"pk",sid:"ab12"}' >"$META/vl1.meta"
l_vl=$(node_link vl1 1.2.3.4)
[[ "$l_vl" = 'vless://11111111-1111-4111-8111-111111111111@1.2.3.4:20002?'* && "$l_vl" != *allowInsecure* && "$l_vl" = *'security=reality'* ]] && ok 'VLESS REALITY link clean' || ng "VLESS link got [$l_vl]"

jq -n '{name:"at1",type:"anytls",port:20003,password:"pw1",domain:"a.edu",pbk:"pk",sid:"ab12"}' >"$META/at1.meta"
l_at=$(node_link at1 1.2.3.4)
[[ "$l_at" = 'anytls://pw1@1.2.3.4:20003?'* && "$l_at" != *allowInsecure* ]] && ok 'AnyTLS link clean' || ng "AnyTLS link got [$l_at]"

jq -n '{name:"tu1",type:"tuic",port:20004,uuid:"22222222-2222-4222-8222-222222222222",password:"pw2"}' >"$META/tu1.meta"
jq -n '{inbounds:[{tls:{alpn:["h3"]}}]}' >"$CONF/tu1.json"
l_tu=$(node_link tu1 1.2.3.4)
[[ "$l_tu" = *'udp_relay_mode=native'* && "$l_tu" = *'alpn=h3'* && "$l_tu" = *'allow_insecure=1'* ]] && ok 'TUIC v5 link has udp_relay_mode' || ng "TUIC link got [$l_tu]"

jq -n '{name:"hy1",type:"hysteria2",port:20005,password:"pw3",hop:"20010-20019"}' >"$META/hy1.meta"
l_hy=$(node_link hy1 1.2.3.4)
[ "$l_hy" = 'hysteria2://pw3@1.2.3.4:20010-20019/?insecure=1#hy1' ] && ok 'Hy2 hopping link' || ng "Hy2 link got [$l_hy]"

# export_all_links fetches public_ip once and prints pure URI lines (skipping non-URI direct nodes)
jq -n '{name:"rawdir",type:"direct",port:20006,host:"8.8.8.8",target_port:53}' >"$META/rawdir.meta"
: >"$TMPD/ip_calls"
public_ip() { echo x >>"$TMPD/ip_calls"; printf '1.2.3.4'; }
rm -f "$META/n1.meta"
all_out=$(export_all_links)
unset -f public_ip
ip_calls=$(wc -l <"$TMPD/ip_calls" | tr -d '[:space:]')
uri_lines=$(printf '%s\n' "$all_out" | grep -c '^[a-z0-9]*://' || true)
[ "$ip_calls" = 1 ] && [ "$uri_lines" = 5 ] && [[ "$all_out" != *'TCP+UDP'* && "$all_out" = *'跳过 1 个'* ]] \
  && ok 'export_all_links fetches IP once and emits 5 clean URIs' || ng "export_all_links calls=$ip_calls lines=$uri_lines out=$all_out"

echo "=== SUMMARY: pass=$pass fail=$fail ==="
[ "$fail" -eq 0 ]
