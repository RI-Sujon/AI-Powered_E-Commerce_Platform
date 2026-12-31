# Creates one database, with its own user, on a server that already exists. Safe to run again and again.
set -eu

# Reads one value from a connection string, for example Host from "Host=a;Database=b;..."
get() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p"; }

# Sign in as the server admin...
export PGHOST="$(get "$ADMIN_CONNECTION" Host)"
export PGUSER="$(get "$ADMIN_CONNECTION" Username)"
export PGPASSWORD="$(get "$ADMIN_CONNECTION" Password)"
export PGSSLMODE=require

# ...and create what the app's own connection string asks for.
export NEW_DB="$(get "$ConnectionStrings__DefaultConnection" Database)"
export NEW_USER="$(get "$ConnectionStrings__DefaultConnection" Username)"
export NEW_PASSWORD="$(get "$ConnectionStrings__DefaultConnection" Password)"

psql -v ON_ERROR_STOP=1 -d postgres <<'SQL'
\getenv db NEW_DB
\getenv usr NEW_USER
\getenv pw NEW_PASSWORD
SELECT format('CREATE ROLE %I LOGIN', :'usr') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'usr') \gexec
ALTER ROLE :"usr" PASSWORD :'pw';
GRANT :"usr" TO CURRENT_USER;
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'usr') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db') \gexec
\connect :db
CREATE EXTENSION IF NOT EXISTS vector;
SQL
echo "Database $NEW_DB is ready"
