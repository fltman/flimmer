# Running your own server

Flimmer needs no server: with **Work on This Mac** your projects are kept on your Mac, and everything from the canvas to rendering the film works there ([Working on this Mac](22-working-on-this-mac.md)). You run a Flimmer server when you want to **work together**: several people in the same project at once, with members and roles, invites, presence and team chat ([Collaboration](16-collaboration.md)). ComfyUI also goes through a server.

There is no central or hosted Flimmer server: you, or your team, start one on a Mac or another computer, and point the app at it. The server is free and open source under the MIT license, like the app. It lives in its own public repository, [github.com/fltman/flimmer-server](https://github.com/fltman/flimmer-server).

This chapter has these parts:

- **[Set up your own Flimmer server](#set-up-your-own-flimmer-server)**: where the server comes from and what it takes.
- **[Try a server on your Mac](#try-a-server-on-your-mac)**: a server for trying collaboration, with the server's embedded database. No Docker, no PostgreSQL.
- **[Operating a server](#operating-a-server)**: a server with PostgreSQL that you keep, back up and update.

**For a server that other people reach**, on a Mac, a Linux computer or a rented server (a VPS), follow the server's own guide, **Setting up a Flimmer server** ([`docs/SERVER-SETUP.md`](https://github.com/fltman/flimmer-server/blob/main/docs/SERVER-SETUP.md) in the server's repository): it has every step with a check, the HTTPS proxy, the firewall, the first administrator, tried backups and updates.

The last part of the chapter is about the app's side: [signing in, accounts and invites](#signing-in-to-a-server).

## Set up your own Flimmer server

The server's code is at **[github.com/fltman/flimmer-server](https://github.com/fltman/flimmer-server)**. Its README starts with a quick start for one machine, lists every setting, and says how to connect the app; the steps below follow it.

```sh
git clone https://github.com/fltman/flimmer-server
```

**What it takes:**

- a Mac, a Linux computer or a rented server (a VPS) that the people you work with can reach;
- **Node.js 26.13.1** with npm;
- **Docker** with Docker Compose 2.24 or later, for the PostgreSQL 16 database (or a PostgreSQL 16 of your own);
- **ffmpeg** and **ffprobe** 8.0 or later, for rendering, audio and exports: `brew install ffmpeg` on a Mac, or a build from [ffmpeg.org](https://ffmpeg.org/download.html);
- `openssl`, to make the secrets;
- a terminal, and some time: the first setup downloads the database image and the server's packages.

The server needs no AI keys: every workspace adds its own in Flimmer ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

**The short way:** start the database with Docker, make a `.env` with random secrets, install and build, create the tables, start the server, and check `http://localhost:3001/health`. The README has the commands in one block; [Operating a server](#operating-a-server) below explains each step. Then choose **Connect to a Server** in Flimmer and type the server's address ([Signing in to a server](#signing-in-to-a-server)).

**When others reach it over the internet**, follow **Setting up a Flimmer server** ([`docs/SERVER-SETUP.md`](https://github.com/fltman/flimmer-server/blob/main/docs/SERVER-SETUP.md)) instead: production mode, HTTPS, the firewall, the first administrator and backups.

**No server at all:** if you work alone, you need none of this. Choose **Work on This Mac** and Flimmer keeps your projects on your Mac, with nothing to install ([Working on this Mac](22-working-on-this-mac.md)). You can move a project to a server later as a project package ([Projects](03-projects.md)).

## Try a server on your Mac

The server can run on its **embedded database** (PGlite: PostgreSQL compiled to WebAssembly, inside the server's own process). It behaves as a server with PostgreSQL in everything else. This is the quickest way to try collaboration, with two Macs or two accounts. For a server you rely on, use PostgreSQL ([Operating a server](#operating-a-server)): the embedded database does not force its writes to disk, so a power cut can damage it.

You need **Node.js 26.13.1** with npm, and **ffmpeg** and **ffprobe** on the `PATH` for rendering, audio and exports. In a terminal, in the server repository's root folder:

1. **The configuration.** Copy `.env.example` to `.env` and set the two secrets that sign sign-ins, `JWT_SECRET` and `JWT_REFRESH_SECRET`, to two different long random strings; make each with `openssl rand -hex 32`. `DATABASE_URL` is not needed with the embedded database. Keep `.env` private.

   ```sh
   cp .env.example .env
   ```

2. **Install and build.**

   ```sh
   cd server
   npm ci
   npm run build
   ```

   `npm ci` downloads the server's packages, exactly the versions in its lock file.

3. **Start it on the embedded database.** `DB_DRIVER=pglite` chooses the embedded database and `PGLITE_DIR` its folder (without `PGLITE_DIR` the database is in memory and gone when the server stops). The database is created and brought up to date by itself the first time.

   ```sh
   DB_DRIVER=pglite PGLITE_DIR="$PWD/trial-db" npm run dev
   ```

   When it is ready, the terminal shows `Flimmer server 1.0.0 running on http://localhost:3001`. Without mail settings it also says that mails are written to the terminal (a password-reset link then appears there).

4. **Check it.** `curl http://localhost:3001/health` answers `{"status":"ok","name":"flimmer-server",…}`.

5. **Connect Flimmer.** In Flimmer, choose **Connect to a Server** at the first start, or later under **Flimmer › Settings… › Way of Working**. The sign-in card shows **Server Address** with `http://localhost:3001`. Click **Create Account**: registration is open on a server that does not run with `NODE_ENV=production`.

To try with a second person, start Flimmer on another Mac on the same network and type this Mac's address, for example `http://studio-mac.local:3001`. The server listens on every network interface unless you set `HOST=127.0.0.1`.

Stop the server with Control-C. Start it again with the same command; the trial database is in `server/trial-db`, the media in `server/uploads`. Remove both folders to start over.

Projects you made with **Work on This Mac** are not moved to the server. To bring one over, export it as a project package and import it on the server ([Projects](03-projects.md)).

## Operating a server

A server you keep runs on **PostgreSQL**. The server repository's `docker-compose.yml` has a PostgreSQL 16 for it; you can use a PostgreSQL server of your own instead.

### What it needs

- **Node.js 26.13.1** with npm.
- **PostgreSQL 16**: with Docker and Docker Compose, the bundled one (port 5432), or your own.
- **ffmpeg** and **ffprobe** on the `PATH`.
- Disk space for uploads and generated media, which the server keeps as files in its `uploads/` folder (`server/uploads/` with `npm run dev`; set `UPLOADS_DIR` to put them elsewhere, for example on another disk).

The server listens on port **3001** (`PORT`), on every network interface unless `HOST` says otherwise (`HOST=127.0.0.1`: this machine only).

### First-time setup

From the server repository's root folder:

1. **Start the database.**

   ```sh
   docker compose up -d postgres
   ```

   Only `postgres` is needed. The first time, Docker downloads the PostgreSQL image (a few hundred megabytes). The compose file also defines a development container for the server, which these steps do not use.

2. **Create the configuration file.** Copy `.env.example` to `.env` (in the repository root, or as `server/.env`). It lists every variable the server reads, what it does and whether it is required. Three are required:

   - `DATABASE_URL`: the PostgreSQL connection string; the example matches the bundled database;
   - `JWT_SECRET` and `JWT_REFRESH_SECRET`: two different long random strings, each from `openssl rand -hex 32`.

   The server refuses to start without them, and says which are missing. It refuses the placeholder secrets from `.env.example` unless `NODE_ENV=development`. With `NODE_ENV=production` it also refuses the bundled database's development password, any known placeholder, a JWT secret shorter than 32 bytes and the same value for both. Under `npm run dev` the terminal then waits: correct `.env`, press Control-C and start again. A variable that is set in the environment wins over the same line in `.env`.

3. **Install, build and create the tables.**

   ```sh
   cd server
   npm ci
   npm run build
   npm run db:migrate
   ```

   `db:migrate` applies the server's numbered migrations and prints what it did: the first time `Schema 0 → N: 0001_init, …` (N is the newest migration), after that that the schema is up to date. It runs from what `npm run build` made, so build first. The server checks the version when it starts and does not start on a database that is older or newer than itself; it names what to do.

4. **Start it.**

   ```sh
   npm run dev
   ```

   `npm run dev` restarts the server when its code changes; `npm start` runs the built server without watching. `curl http://localhost:3001/health` says that the process is alive. `curl http://localhost:3001/health/ready` also asks the database: `{"db":"ok"}`, or status 503 with `"db":"unavailable"` when it does not answer within three seconds. A macOS warning that `Class GNotificationCenterDelegate is implemented in both` two libraries comes from two image libraries and can be ignored.

Stop the server with Control-C, and the database with `docker compose stop` in the repository root. Next time, `docker compose start postgres` starts the container that is there (it downloads nothing), and then `npm run dev`.

### Settings in `.env`

The server is configured only through environment variables (or `.env`). The ones you are most likely to need besides the three above:

| Variable | What it does |
|---|---|
| `NODE_ENV=production` | Production mode: the stricter checks above, and registration closed by default. |
| `PUBLIC_URL` | The address the clients use, for a server behind a proxy or a domain. |
| `PORT`, `HOST` | The port (3001) and the interface to listen on (all, or `127.0.0.1`). |
| `UPLOADS_DIR` | Where the media files are kept. |
| `REGISTRATION` | `open` or `closed`: whether **Create Account** in the app makes accounts. **`closed` is the default with `NODE_ENV=production`**; then accounts come from invites or from `npm run user:create`. `open` (the default otherwise) lets anybody who reaches the server register. |
| `TRUST_PROXY` | Behind a reverse proxy: `loopback` for a proxy on the same machine, else the proxy's address or range, or `none` when the server is reached directly. Without it every client has the proxy's address, and the sign-in limits count all clients as one. With `NODE_ENV=production` and `HOST=127.0.0.1` the server refuses to start until it is set. `true` is refused. |
| `SETTINGS_ENCRYPTION_KEY` | Encrypts the API keys the workspaces store ([below](#encrypting-the-stored-keys)). |
| `MEDIA_SIGNING_SECRET` | Signs the picture addresses of a project's shared review page. With `NODE_ENV=production` and no value, nothing is signed and such a page has no pictures. Flimmer itself makes no such pages. |
| `SERVER_ADMIN_EMAILS` | The server's administrators (comma-separated addresses): who may change the ComfyUI connection and read the server's missing-media report. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM` | Mail for password resets. With `SMTP_HOST`, `SMTP_FROM` is required. Without `SMTP_HOST`, mails are written to the server's terminal. |
| `AUTO_ANALYZE_UPLOADS` | Automatic image descriptions, off by default ([below](#automatic-image-descriptions)). |
| `COMFYUI_WS_URL`, `COMFYUI_ALLOWED_HOSTS` | The ComfyUI connection ([ComfyUI](#comfyui)). |
| `OPENROUTER_API_KEY`, `FAL_KEY`, `OPENAI_API_KEY` and the other provider keys | The server's own keys, used for a workspace that has none of its own ([below](#api-keys-for-the-ai-features)). |

No secret has a built-in default, so nothing works by accident with a known password or key.

### API keys for the AI features

The server needs no AI keys to run. Paid features run on the **workspace's keys**, which its owner and administrators add in the app: **Flimmer › Workspace Settings…**, the **API Keys** tab ([Workspace and account](17-workspace-and-account.md)). Keys are stored on your server, shown masked, and used for everyone in that workspace. A workspace's key for a provider also covers text (the Copilot, the screenplay tools and image analysis) when the workspace's text model is at that provider, for example an OpenRouter key with an OpenRouter model.

The server's own keys in `.env` are used for a workspace that has no key of its own for that provider, so they apply to every workspace on the server; a workspace's key always comes first. Leave them out if each workspace should bring its own.

A server never offers ElevenLabs voices: ElevenLabs' terms make a key personal, so voices exist only when Flimmer works on its own on a Mac, with the user's own key. Which provider does what, and what is paid, is in [AI services, keys and costs](07-ai-services-keys-and-costs.md).

### Encrypting the stored keys

Set **`SETTINGS_ENCRYPTION_KEY`** in `.env`. With it, the workspaces' API keys and the keys of custom models are encrypted in the database; without it they are stored as plain text, the server warns in one line when it starts, and the workspace's owner and administrators see a warning on the **API Keys** tab. Make a key with:

```sh
openssl rand -base64 32
```

Restart the server, then encrypt what is already stored, from the `server` folder:

```sh
npm run secrets:encrypt               # counts only: nothing is changed
npm run secrets:encrypt -- --apply    # encrypts the stored keys in place
```

It prints numbers only, never a key, and can be run again. **Keep the key safe, and not with the database backups**: a dump without the key gives nobody the stored keys. If the key is changed or lost, the stored keys cannot be read; the server refuses what needs them, the app says which, and the keys are entered again. The server repository's `docs/SECRETS.md` lists every secret the server keeps and how.

### Automatic image descriptions

`AUTO_ANALYZE_UPLOADS=true` has the server send every new image in a project (uploaded or generated) to an AI vision model (OpenRouter, Gemini 2.5 Flash), so that images can be found by their content. It is **off by default**, because every image is then a paid call of unknown price, and nobody is asked per image. It runs on the server's `OPENROUTER_API_KEY`; a workspace's own key only when its owner or an administrator turns on **Use Our Key for Automatic Image Analysis** in the workspace settings.

New versions of a picture (saves from Glimmer or Photoshop, edits fetched in later), covers from Glimmer, video, sound and 3D models are never sent. When it is on, everybody who signs in sees a line above every project: **Automatic image analysis is on: every image that is uploaded or generated is sent to … and costs money …**, with whose key pays.

### Where your data lives

| Data | Where |
|---|---|
| Users, workspaces, projects, scripts, settings and workspace API keys | The PostgreSQL database (`DATABASE_URL`); with the bundled Compose file the Docker volume `postgres_data` (`docker volume ls` shows it with the project name in front). |
| Uploaded and generated media | The `uploads/` folder (`server/uploads/` with `npm run dev`, or `UPLOADS_DIR`). |

Nothing is sent to us. Data leaves your server only when someone runs an AI action, which sends what that action needs to the chosen provider, and for automatic image descriptions if you turned them on. `docker compose down -v` deletes the database volume and every project in it.

### Emptying the trash

Nothing on a server is removed from a trash automatically. Each trash has its own command, run from the `server` folder. **Nothing is removed without `--apply`**: without it the command only lists what would go, and changes nothing. Back up first.

- **Deleted files (assets).** An image or film deleted in Flimmer goes to the trash; its file stays on the server and can be restored.

  ```sh
  npm run purge:assets -- --older-than 30d
  npm run purge:assets -- --older-than 30d --apply
  ```

  The age can also be `12h`, `45m` or `90s`. Each asset is checked again just before it goes; one that is used again stays. Every deleted file is logged in `server/uploads/.purge-log/` (or `--log <file>`).

- **Deleted stories, scenes and shots** ([Storyboard and shots](09-storyboard-and-shots.md)):

  ```sh
  npm run purge:structure -- --older-than 30d
  npm run purge:structure -- --older-than 30d --apply
  ```

  With a story go its scenes and shots, with a shot its clips and takes, with a scene its canvas objects, comments, reference pins and saved canvases. Images, video and sound stay in the library (purge them with `purge:assets`), and no file is deleted. In Flimmer, **Trash…** shows how old the oldest item is, so tell your users which age you use.

- **Projects in the trash.** `npm run purge:projects` (with `-- --older-than 30d` to narrow it) **only lists** the projects in the trash with what each holds. Removing a project for good is not built: with `--apply` the command says so and stops. A project in the trash can always be restored in the app ([Projects](03-projects.md)).

### Finding media files that are missing

A server can lose media files while its database still lists them (a replaced disk, an uploads folder left out of a backup). To see what is missing, from the `server` folder:

```sh
npm run media:check            # counts per workspace and project
npm run media:check -- --json  # the same as JSON
```

It changes nothing, prints ids and counts only, and ends with status 3 when something is missing. A server administrator can read the same report with file names through `GET /api/admin/media/missing`; every member sees their own project's list in the app ([Troubleshooting](21-troubleshooting.md)). Put missing files back in the uploads folder from a backup, under the same names, and they show again within half a minute.

### Backing up

Back up the database and the uploads folder together, so that rows and files match. From the repository's root folder:

```sh
# The database (bundled Compose database), in PostgreSQL's own format
docker compose exec -T postgres pg_dump -U videoproducer -Fc videoproducer > flimmer-db-$(date +%F).dump

# The media files
tar czf flimmer-uploads-$(date +%F).tgz -C server uploads
```

To restore, load the dump into an empty database with `pg_restore -d "$DATABASE_URL" flimmer-db-<date>.dump` and unpack the uploads archive into `server/`. Try a restore now and then, into a database of its own, and run `npm run media:check` against it. **Setting up a Flimmer server** shows how on a schedule.

Keep a copy of `.env` somewhere safe, apart from the dumps: changing `JWT_SECRET` or `JWT_REFRESH_SECRET` signs every user out, and without `SETTINGS_ENCRYPTION_KEY` the stored keys in a dump cannot be read.

### Updating the server

Back up first. Then, from the repository's root folder:

```sh
git pull
cd server
npm ci
npm run build
npm run db:migrate
```

Restart the server and check `curl http://localhost:3001/health`. Do not skip `db:migrate`: the server does not start on an older database, and says so with the command. There are no migrations back; to go back, restore the backup taken before the update, check out the older version and build it.

Update the server when you update Flimmer. The app needs server version **1.0.0** or later and checks it at sign-in and at start. An older server stops the sign-in with **The server runs Flimmer …, but the app needs at least 1.0.0. Update your server.**, and a server that states no version with **The server is too old: it states no version …**. When you are already signed in, the same message is an orange banner at the top of the window, with the link **Running Your Own Server** to this chapter.

### ComfyUI

The server can pass images and workflows on to a ComfyUI of your own ([The canvas](04-canvas.md) describes the panel). There is one connection for the whole server.

- **Where it points:** `COMFYUI_WS_URL` in `.env` (for example `ws://localhost:8188/ws`). The server connects when it starts, and again when the connection drops.
- **Who may change it in the app:** only a **server administrator**, an address in `SERVER_ADMIN_EMAILS`. An administrator sees **Connect** and **Disconnect…** in the ComfyUI panel, for addresses on the hosts in `COMFYUI_ALLOWED_HOSTS` (by default the server's own machine). With `SERVER_ADMIN_EMAILS` empty nobody can change it in the app. Owning a workspace does not count.
- **What a workflow can do:** anyone who may edit in a workspace can save and queue workflows, and the server passes a workflow on to ComfyUI exactly as it is. Whoever may queue workflows can make your ComfyUI do anything ComfyUI can: read and write files on its machine, fetch addresses its network reaches, and run its custom nodes. Connect only a ComfyUI on a machine and network where that is acceptable for everybody with edit rights on your server.

### Running the server on another machine

You can run the server on a separate Mac, a Linux machine or a rented server, and point every copy of Flimmer at it. **Setting up a Flimmer server** ([`docs/SERVER-SETUP.md`](https://github.com/fltman/flimmer-server/blob/main/docs/SERVER-SETUP.md)) has every step; in short:

- `NODE_ENV=production` and `PUBLIC_URL` set to the address the clients use. Registration is then closed: make the first administrator on the server, and let everybody else join with an invite link.

  ```sh
  cd server
  npm run user:create -- --email you@example.com --name "You" --server-admin
  ```

  `user:create` asks for the password in the terminal without showing it. Put the address in `SERVER_ADMIN_EMAILS` first; an address in that list can only be made this way.
- Secrets made with `openssl rand` and kept in `.env`; the server does not start with the development passwords of the bundled compose file.
- Only ports 80 and 443 open, to an HTTPS proxy (the guide uses Caddy), with `TRUST_PROXY` set; never the database's port.
- Everybody signs in with their own account, and a workspace's API keys are shared by its members.

### After the server has moved

Flimmer stores the address of each of the server's own files as a path (`/uploads/…`) and reads it from whichever server it is connected to, so you can change the server's port, host name or `PUBLIC_URL` and every project's pictures, films and sound still show. If you want every stored address in one form, the server has a script for it (back up first):

```sh
cd server
npm run normalize:urls                                           # shows what would change, writes nothing
npm run normalize:urls -- --apply                                # writes it, all or nothing
npm run normalize:urls -- --also-host old-name.example.com --apply
```

It rewrites addresses on `localhost` and on the addresses in the server's configuration (`PUBLIC_URL`, `API_URL`, `UPLOADS_ORIGINS`); another host only when you name it with `--also-host`. Text that a user wrote (notes, screenplay text, comments, prompts) is never changed.

## Signing in to a server

When Flimmer works with a server and has no saved sign-in, it shows the sign-in card, **Sign In to Flimmer**.

![The sign-in card, with the Server Address field at the top, the link to Running Your Own Server, the email field showing the placeholder name@example.com, Password, Forgot Your Password?, Create Account and Have an Invite Link?](../screens/sign-in.webp)

1. Check **Server Address** at the top. The default is `http://localhost:3001`. Type the full address, with `http://` or `https://` and the port, for example `http://studio-mac.local:3001`. The link **Running Your Own Server** under the field opens this chapter.
2. Type your **Email** and **Password**.
3. Click **Sign In** or press Return.

Flimmer keeps your sign-in in the macOS keychain, separately for each server address, and signs you in by itself next time. When the sign-in can no longer be renewed, the card comes back with **The session has expired. Sign in again.**.

When the sign-in fails because of the server, the card says which problem it is:

- **Could not reach the server…**: nothing answered at the address. Start the server, or correct the address.
- **The address answers but does not seem to be a Flimmer server. Check the server address.**: something else answers there, such as another web server or a database. Check the address and the port.
- **The server address is not a valid address, such as http://localhost:3001.**: the address is incomplete.
- **The server runs Flimmer …, but the app needs at least 1.0.0.** or **The server is too old…**: update the server ([Updating the server](#updating-the-server)).

**Attempts are limited.** The server allows 20 wrong sign-ins in 15 minutes for one address from one computer, and 50 from one computer. Over the limit the card says **Too many attempts. Wait a while and try again.**, even for the right password. Nobody can lock someone else out of their account: for an address that many computers try, the server only answers more slowly.

**Changing server, signing out.** The server address can also be changed under **Flimmer › Settings…** (⌘,), the **Server** tab, while you are signed out; while you are signed in it only shows the address, because each server has its own accounts. To sign out, open the account menu (the person icon at the top of the project list) and choose **Sign Out**. **Sign Out** exists only with a server; when Flimmer works on this Mac there is nothing to sign out of. To stop using a server, choose **Work on This Mac** under **Settings… › Way of Working**. Signing out asks first when drafts or unsaved changes are kept on this Mac ([Screenplay](11-screenplay.md#what-is-kept-on-this-mac)).

### Creating an account

Click **Create Account** on the sign-in card. Enter your **Name**, **Email**, a **New Password** of at least 8 characters and the same again under **Repeat Password**, and click **Create Account**.

Flimmer signs you in straight away. Every new account gets a workspace of its own, named after you, for example **Nora Nyberg's workspace**. Others can invite you to theirs.

A server in production mode usually has registration closed. **Create Account** then answers **This server does not take new accounts from the app. Ask whoever runs the server to make an account for you.**. Ask for an invite link instead.

### Invite links

A workspace's owner or an administrator makes an invite link in the app ([Workspace and account](17-workspace-and-account.md)); it works once, for 7 days or less, and can be locked to an address. An invite lets a person make an account also when registration is closed. Open the link on your Mac, or click **Have an Invite Link?** on the sign-in card, paste it in **Invite Link** and click **Show Invitation**. The link says which server and workspace it is for.

### Forgotten password

1. Click **Forgot Your Password?**, type your e-mail and click **Send Link**.
2. If an account exists for that address, the server mails a reset link that is valid for one hour. The card switches to **Choose a New Password**.
3. Paste the whole link from the mail, or just its code, into **Link or Code**, type the new password twice and click **Save Password**.
4. Sign in with the new password.

If you already have a link, **I Have a Code** goes straight to step 3. Reset mails need a mail server in the server's configuration (`SMTP_HOST`); without one, the server writes the mail, with the link, in its terminal.
