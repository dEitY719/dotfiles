#!/bin/sh
# shellcheck shell=bash
# shell-common/tools/integrations/mysql.sh
# MySQL service bootstrap and helpers (bash/zsh compatible)

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

: <<'MYSQL_DOC'
==========================================================
MySQL Dotfiles Helper - Getting Started Guide
==========================================================

1) 설치 (Ubuntu / WSL)
------------------------
# sudo apt update
# sudo apt install -y mysql-server mysql-client

2) MySQL 서비스 관리
------------------------
# 서비스 시작
sudo service mysql start
# 서비스 상태 확인
sudo service mysql status   # active (running) 확인

3) root 계정 비밀번호 설정 및 유저/DB 생성
-----------------------------------
# root 패스워드 변경 (MySQL 8.x 기준)
sudo mysql -u root <<'SQL'
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY 'change_me_root_pw';
FLUSH PRIVILEGES;
SQL

# 앱 전용 유저/DB 생성 (개발 / 테스트)
mysql -u root -pchange_me_root_pw <<'SQL'
CREATE USER 'dmc_user'@'localhost' IDENTIFIED BY 'change_me_strong_pw';
CREATE DATABASE dmc_playground_dev;
CREATE DATABASE dmc_playground_test;
GRANT ALL PRIVILEGES ON dmc_playground_dev.* TO 'dmc_user'@'localhost';
GRANT ALL PRIVILEGES ON dmc_playground_test.* TO 'dmc_user'@'localhost';
FLUSH PRIVILEGES;
SQL

4) 접속 테스트
---------------
mysql -u dmc_user -pchange_me_strong_pw -D dmc_playground_test -e "SHOW DATABASES;"

5) Dotfiles MySQL Helper Functions
----------------------------------------
# 서비스 기반 mysql 접속
mysql_<service>   # 예: mysql_dmc_dev, mysql_dmc_test

# 등록된 서비스와 URI 확인
mysql_list [true] 
#   true 옵션: 서비스 목록만 간결하게 출력
#   false/없음: full URI 정보와 alias 포함

# mysql 명령어 직접 실행
mysql_cmd <service> <command>
# 예: mysql_cmd dmc_dev "SHOW TABLES;"
#      mysql_cmd dmc_test "DESCRIBE mytable;"

# MySQL 서버 제어
mysql_server <start|stop|restart|reload|status>
# 예: mysql_server start
#      mysql_server status

6) WSL 환경에서 MySQL 서비스 로그/경고 통일 가이드
----------------------------------------------------------
# 상황
# - PC-B (WSL Ubuntu 22.04)에서는 초기 설치 후 systemd 비활성 상태
# - MySQL 서비스 상태 확인 시 init.d / mysqladmin 기반 출력
# - "su: cannot change directory to /nonexistent" 경고 발생 가능
# - Perl locale warning 발생 가능

# 1. WSL systemd 활성화
#  - /etc/wsl.conf 수정
sudo nano /etc/wsl.conf
# 내용 추가:
[boot]
systemd=true

#  - WSL 완전 종료 후 재시작 (Windows PowerShell)
wsl --shutdown
wsl

#  - 활성 확인
ps -p 1 -o comm=
# 출력이 'systemd' 여야 정상

# 2. MySQL systemd 서비스 enable / start
sudo systemctl enable mysql
sudo systemctl start mysql
sudo systemctl status mysql
# 출력이 PC-A와 동일하게 Active / Loaded / CGroup 형태로 표시

# 3. /nonexistent 홈 디렉토리 경고 제거
#  - MySQL 계정이 현재 실행 중이면 중지 필요
sudo systemctl stop mysql
#  - mysql 계정 홈 디렉토리 변경
sudo usermod -d /var/lib/mysql mysql
sudo chown -R mysql:mysql /var/lib/mysql
#  - MySQL 재시작
sudo systemctl start mysql
sudo systemctl status mysql
# 경고 사라지고 PC-A와 동일하게 깔끔한 로그 확인 가능

# 4. Perl locale warning 제거 (선택 사항)
# sudo apt update
# sudo apt install locales -y
# sudo locale-gen en_US.UTF-8
# sudo update-locale LANG=en_US.UTF-8
# source /etc/default/locale
# Perl 경고 메시지 사라짐

# 주의 사항
# - 반드시 WSL 배포판을 --shutdown 후 재시작 해야 systemd 활성화 적용
# - /nonexistent 경고는 기능상 문제는 없지만, 개발 환경 통일을 위해 변경 권장
# - 모든 단계 수행 후 mysql systemctl 상태 확인으로 정상 여부 체크

==========================================================
MYSQL_DOC

# -------------------------------
# Service list (format: service db user pass)
# Prefixed: postgresql.sh loads later and resets the plain name `services`.
# -------------------------------
_mysql_services=(
    "dmc_dev dmc_playground_dev dmc_user change_me_strong_pw"
    "dmc_test dmc_playground_test dmc_user change_me_strong_pw"
)

MYSQL_CNF_FILE="$HOME/.my.cnf"

# -------------------------------
# 0) MySQL Config Update Function
# -------------------------------
mysql_update_config() {
    local tmp
    # Atomic replace (#2429): shells starting together raced on rm/touch/chmod.
    # mktemp creates 0600 (the password file is never 644), and the same
    # directory keeps mv a rename on one filesystem, so readers always see a
    # complete old or new file. Never rm -f the target itself.
    tmp=$(mktemp "${MYSQL_CNF_FILE}.XXXXXX") || return 1

    # 서비스 배열 기반으로 .my.cnf 내용을 임시 파일에 생성
    # Subshell so `exit 1` on a failed write (disk full) stops only the loop.
    if ! (
        for entry in "${_mysql_services[@]}"; do
            service_name=$(echo "$entry" | awk '{print $1}')
            db_name=$(echo "$entry" | awk '{print $2}')
            db_user=$(echo "$entry" | awk '{print $3}')
            db_pass=$(echo "$entry" | awk '{print $4}')

            cat <<EOF || exit 1

[client_$service_name]
user=$db_user
password=$db_pass
host=localhost
database=$db_name
EOF
        done
    ) >"$tmp"; then
        rm -f "$tmp"
        return 1
    fi

    # 내용이 같으면 건드리지 않는다 (셸마다 재작성하지 않음)
    if [ -f "$MYSQL_CNF_FILE" ] && cmp -s "$tmp" "$MYSQL_CNF_FILE"; then
        rm -f "$tmp"
    elif ! mv -f "$tmp" "$MYSQL_CNF_FILE"; then
        rm -f "$tmp"
        return 1
    fi
    # Best-effort: the cmp branch keeps an old 644 file. Never fail shell start.
    chmod 600 "$MYSQL_CNF_FILE" 2>/dev/null || :
}

# -------------------------------
# 1) Auto-run config refresh
# (The file-level guard at the top already restricts loading to
#  interactive shells or DOTFILES_FORCE_INIT=1 contexts.)
# -------------------------------
mysql_update_config

# -------------------------------
# 2) Service-specific MySQL functions
# Predefined functions for each service (prevents eval complexity)
# Each function passes arguments through --defaults-group-suffix
# -------------------------------
mysql_dmc_dev() {
    mysql --defaults-group-suffix=_dmc_dev "$@"
}

mysql_dmc_test() {
    mysql --defaults-group-suffix=_dmc_test "$@"
}

# -------------------------------
# 3) MySQL alias list
# -------------------------------
mysql_list() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) mysql_help service; return 0 ;; esac
    local service_only="$1"
    local entry service_name db_name db_user db_pass alias_name

    if [ "$service_only" = "true" ]; then
        ux_table_header "Service Name" "Alias" ""
        for entry in "${_mysql_services[@]}"; do
            service_name=$(echo "$entry" | awk '{print $1}')
            alias_name="mysql_${service_name}"
            ux_table_row "$service_name" "$alias_name" ""
        done
    else
        ux_table_header "Service Name" "Alias" "Connection Info"
        for entry in "${_mysql_services[@]}"; do
            service_name=$(echo "$entry" | awk '{print $1}')
            db_name=$(echo "$entry" | awk '{print $2}')
            db_user=$(echo "$entry" | awk '{print $3}')
            db_pass=$(echo "$entry" | awk '{print $4}')
            alias_name="mysql_${service_name}"

            # Hide password in display if needed, but showing connection string for now
            local conn_str="mysql://${db_user}:***@localhost:3306/${db_name}"
            ux_table_row "$service_name" "$alias_name" "$conn_str"
        done
    fi
}

# -------------------------------
# 4) MySQL command helper
# -------------------------------
# Listing order for mysql_cmd; every key has a template in _mysql_cmd_template.
_mysql_cmd_keys='databases tables version describe status uptime processlist engines variables'

_mysql_cmd_template() {
    case "$1" in
        databases) printf '%s\n' "SHOW DATABASES;" ;;
        tables) printf '%s\n' "SHOW TABLES;" ;;
        version) printf '%s\n' "SELECT VERSION();" ;;
        describe) printf '%s\n' "DESCRIBE {arg};" ;;
        status) printf '%s\n' "SHOW GLOBAL STATUS LIKE 'Threads_connected';" ;;
        uptime) printf '%s\n' "SHOW GLOBAL STATUS LIKE 'Uptime';" ;;
        processlist) printf '%s\n' "SHOW FULL PROCESSLIST;" ;;
        engines) printf '%s\n' "SHOW ENGINES;" ;;
        variables) printf '%s\n' "SHOW VARIABLES LIKE '{arg}%';" ;;
        *) return 1 ;;
    esac
}

mysql_cmd() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) mysql_help service; return 0 ;; esac
    local argc=$#
    local service="${1:-}"
    [ $# -gt 0 ] && shift
    local user_input_cmd="${1:-}"
    [ $# -gt 0 ] && shift
    local rest_args="$*"
    local template

    if [ -z "$service" ] || [ -z "$user_input_cmd" ]; then
        ux_header "mysql_cmd"
        ux_usage "mysql_cmd" "<service> '<command>'" "Run MySQL command on service"
        echo ""
        ux_section "Available Commands"
        local k
        for k in $_mysql_cmd_keys; do
            template=$(_mysql_cmd_template "$k")
            case "$template" in
                *"{arg}"*) ux_bullet "$k: $template (requires argument)" ;;
                *) ux_bullet "$k: $template" ;;
            esac
        done
        echo ""
        ux_section "Available Services"
        mysql_list true
        # No arguments at all is a help request; a missing command is an error.
        [ "$argc" -eq 0 ]
        return
    fi

    local found=false entry s
    for entry in "${_mysql_services[@]}"; do
        s=$(echo "$entry" | awk '{print $1}')
        if [ "$s" = "$service" ]; then
            found=true
            break
        fi
    done
    if [ "$found" = "false" ]; then
        ux_error "Unknown service: $service"
        mysql_list true
        return 1
    fi

    local sql=""
    if template=$(_mysql_cmd_template "$user_input_cmd"); then
        case "$template" in
            *"{arg}"*)
                if [ -z "$rest_args" ]; then
                    ux_error "'$user_input_cmd' requires an argument"
                    ux_usage "mysql_cmd" "$service $user_input_cmd <arg>" ""
                    return 1
                fi
                # Not ${//}: bash 5.2+ expands "&" in an unquoted replacement.
                sql="${template%%"{arg}"*}${rest_args}${template#*"{arg}"}"
                ;;
            *) sql="$template" ;;
        esac
    else
        sql="$user_input_cmd"
        [ -n "$rest_args" ] && sql="$sql $rest_args"
        case "$sql" in
            *";") ;;
            *) sql="$sql;" ;;
        esac
    fi

    if [ "$user_input_cmd" = "describe" ]; then
        local output
        # A failed client already printed why; do not report a missing table.
        output=$(mysql --defaults-group-suffix="_$service" -N -s -e "$sql") || return
        if [ -z "$output" ]; then
            ux_warning "Table '$rest_args' does not exist or has no columns"
            return 1
        fi
        echo "$output"
    else
        mysql --defaults-group-suffix="_$service" -e "$sql"
    fi
}

# --------------------------------------
# MySQL server 관리 함수
# --------------------------------------
# Listing order for mysql_server; every action has a text in _mysql_server_desc.
_mysql_server_actions='start stop restart status reload'

_mysql_server_desc() {
    case "$1" in
        start) printf '%s\n' "start the MySQL service" ;;
        stop) printf '%s\n' "stop the MySQL service" ;;
        restart) printf '%s\n' "restart the MySQL service" ;;
        status) printf '%s\n' "show MySQL service status" ;;
        reload) printf '%s\n' "reload MySQL configuration" ;;
        *) return 1 ;;
    esac
}

mysql_server() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) mysql_help service; return 0 ;; esac
    local usage_str
    usage_str=$(printf '%s' "$_mysql_server_actions" | tr ' ' '|')

    local action="${1:-}"

    if [ -z "$action" ]; then
        ux_usage "mysql_server" "<${usage_str}>" "Manage MySQL service"
        ux_section "Commands"
        local cmd
        for cmd in $_mysql_server_actions; do
            ux_bullet "$cmd - $(_mysql_server_desc "$cmd")"
        done
        # Same rule as mysql_cmd: an explicit empty action is an error.
        [ $# -eq 0 ]
        return
    fi

    if _mysql_server_desc "$action" >/dev/null; then
        ux_info "Running: sudo service mysql $action"
        sudo service mysql "$action"
    else
        ux_error "Unknown action: $action"
        ux_usage "mysql_server" "<${usage_str}>" "Manage MySQL service"
        return 1
    fi
}

# MySQL Help Function
