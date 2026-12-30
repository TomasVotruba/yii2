#!/usr/bin/env bash
# usage: trial.sh <db> <image> <group> <variant>...
set -uo pipefail
db=$1; image=$2; group=$3; shift 3
pw='YourStrong!Passw0rd'
mssql() { docker exec database /opt/mssql-tools18/bin/sqlcmd -b -C -S localhost -U SA -P "$pw" -Q "$1"; }
start() {
  docker rm -f database >/dev/null 2>&1
  local tmpfs=()
  case $db in
    mysql)   [ "$1" = tmpfs ] && tmpfs=(--tmpfs /var/lib/mysql)
             docker run -d --name database "${tmpfs[@]}" -p 3306:3306 -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=yiitest "$image" >/dev/null
             probe=(docker exec database mysql -h127.0.0.1 --protocol=tcp -uroot -proot -e 'SELECT 1' yiitest);;
    mariadb) [ "$1" = tmpfs ] && tmpfs=(--tmpfs /var/lib/mysql)
             docker run -d --name database "${tmpfs[@]}" -p 3306:3306 -e MARIADB_ROOT_PASSWORD=root -e MARIADB_DATABASE=yiitest "$image" >/dev/null
             probe=(docker exec database mariadb -h127.0.0.1 --protocol=tcp -uroot -proot -e 'SELECT 1' yiitest);;
    pgsql)   [ "$1" = tmpfs ] && tmpfs=(--tmpfs /var/lib/postgresql)
             docker run -d --name database "${tmpfs[@]}" -p 5432:5432 -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=yiitest "$image" >/dev/null
             probe=(docker exec -e PGPASSWORD=postgres database psql -h 127.0.0.1 -U postgres -c 'SELECT 1' yiitest);;
    mssql)   docker run -d --name database -p 1433:1433 -e SA_PASSWORD="$pw" -e ACCEPT_EULA=Y -e MSSQL_PID=Developer "$image" >/dev/null
             probe=(mssql 'SELECT 1');;
  esac
  for _ in $(seq 90); do "${probe[@]}" >/dev/null 2>&1 && break; sleep 1; done
  [ "$db" = mssql ] && mssql 'CREATE DATABASE yiitest'
  [ "$1" = fast ] || return 0
  case $db in
    mysql)   docker exec database mysql -uroot -proot -e 'SET GLOBAL sync_binlog = 0; SET GLOBAL innodb_flush_log_at_trx_commit = 0; ALTER INSTANCE DISABLE INNODB REDO_LOG;';;
    mariadb) docker exec database mariadb -uroot -proot -e 'SET GLOBAL innodb_flush_log_at_trx_commit = 0;';;
    pgsql)   docker exec database psql -U postgres -c 'ALTER SYSTEM SET fsync = off' -c 'ALTER SYSTEM SET synchronous_commit = off' -c 'ALTER SYSTEM SET full_page_writes = off' -c 'SELECT pg_reload_conf()';;
    mssql)   mssql 'ALTER DATABASE yiitest SET DELAYED_DURABILITY = FORCED';;
  esac || echo "RESULT $db SETTINGS FAILED"
}
status=0
for v in "$@"; do
  args=(--group "$group"); mode=off
  case $v in coverage) mode=coverage; args+=(--coverage-clover=coverage.xml);; esac
  start "$v"
  t=$(date +%s.%N)
  XDEBUG_MODE=$mode vendor/bin/phpunit "${args[@]}" > out.log 2>&1; code=$?
  s=$(echo "$(date +%s.%N) - $t" | bc)
  tail -6 out.log
  echo "RESULT $db $image $v ${s%.*}s exit=$code $(sed 's/\x1b\[[0-9;]*m//g' out.log | grep -aE '^(OK|Tests:)' | tail -1)"
  [ $code = 0 ] || { status=1; grep -aE '^[0-9]+\) ' out.log | head; }
done
exit $status
