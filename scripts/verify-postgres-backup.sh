#!/bin/sh
set -eu

if [ "$#" -ne 1 ] || [ ! -r "$1" ]; then
    printf 'Usage: %s /path/to/tusumba-backup.dump\n' "$0" >&2
    exit 2
fi

image=${POSTGRES_RESTORE_IMAGE:-postgres:16-alpine}
container=$(docker run --detach --pull=never --network none \
    --env POSTGRES_HOST_AUTH_METHOD=trust "$image")
trap 'docker rm --force --volumes "$container" > /dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

attempts=60
until docker exec "$container" pg_isready -h 127.0.0.1 -U postgres -d postgres -q; do
    attempts=$((attempts - 1))
    if [ "$attempts" -eq 0 ]; then
        printf 'The temporary PostgreSQL instance did not start\n' >&2
        exit 1
    fi
    sleep 1
done

docker exec -i "$container" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres <<'SQL'
CREATE ROLE identity;
CREATE ROLE events;
CREATE ROLE ticketing;
CREATE ROLE moderation;
CREATE ROLE notifications;
SQL

docker exec -i "$container" pg_restore --create --exit-on-error \
    --username=postgres --dbname=postgres < "$1"

docker exec -i "$container" psql -X -At -v ON_ERROR_STOP=1 -U postgres -d tusumba <<'SQL'
DO $$
DECLARE
    schema_name text;
BEGIN
    FOREACH schema_name IN ARRAY ARRAY['identity', 'events', 'ticketing', 'moderation', 'notifications'] LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_namespace
            WHERE nspname = schema_name AND pg_get_userbyid(nspowner) = schema_name
        ) OR NOT has_database_privilege(schema_name, current_database(), 'CONNECT') THEN
            RAISE EXCEPTION 'Missing schema owner or database grant for %', schema_name;
        END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_trgm') THEN
        RAISE EXCEPTION 'Missing pg_trgm extension';
    END IF;
END
$$;

SELECT schemaname AS schema, count(*) AS tables
FROM pg_tables
WHERE schemaname IN ('identity', 'events', 'ticketing', 'moderation', 'notifications')
GROUP BY schemaname
ORDER BY schemaname;

SELECT 'identity.users' AS relation, count(*) AS rows FROM identity.users
UNION ALL SELECT 'events.events', count(*) FROM events.events
UNION ALL SELECT 'events.clubs', count(*) FROM events.clubs;
SQL

printf 'Restore verified: %s\n' "$1"
