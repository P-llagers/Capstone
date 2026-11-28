# Supabase Setup (`supabase/`) — Member 2 & Member 3

Supabase (PostgreSQL + Auth + Realtime) provides the SQL database and admin authentication while AWS handles **only AWS IoT Core**.

## Setup Steps

1. Create a new project in the [Supabase Dashboard](https://supabase.com/dashboard).
2. **Run the SQL Schema:**
   - Open **SQL Editor → New query**, paste the contents of `supabase/schema.sql`, and click **Run**.
   - This creates `allowed_users`, `device_state`, and `access_logs`, configures Row Level Security (RLS) for authenticated users, and enables Supabase Realtime on all three tables.
3. **Create an Admin User:**
   - Open **Authentication → Users → Add user** and create at least one email/password admin account for the Flutter login screen.
4. **Copy Credentials to Flutter (`app/`):**
   - Go to **Project Settings → API** and copy the **Project URL** and **`anon` public key**.
   - Put them in `app/lib/config/app_config.dart` (or pass via `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`).
