# Minecraft server on archdesktop

Vanilla Minecraft 26.4 server in Docker Compose on archdesktop
(`10.42.0.12`). It runs the world "James + Caitlin". Players connect at
`mc.dbyte.xyz`.

## First set-up

Run these steps once, in a copy of this directory on archdesktop.

1. Copy the world zip from dionysus and unpack it:

   ```sh
   ssh root@192.168.0.5 'cat "/var/services/homes/distro/Caitlin and James.zip"' >world.zip
   unzip -q world.zip -d data
   mv "data/Caitlin and James" data/world
   rm world.zip
   ```

2. Download the datapacks:

   ```sh
   ./fetch-datapacks.sh
   ```

3. Start the server and read the log until it shows "Done":

   ```sh
   docker compose up -d
   docker compose logs -f
   ```

4. In the game, as `DistroByte`, check the set-up:

   - `/datapack list` shows five datapacks: `vt-afk-display`,
     `vt-anti-enderman-grief`, `vt-classic-fishing-loot`,
     `vt-double-shulker-shells` and `vt-dragon-drops`.
   - `/whitelist list` shows `DistroByte`, `about_8_cakes`, `Riotheunicorn`
     and `roisdois`.
   - `/gamerule minecraft:players_sleeping_percentage` shows `0`.

## Router

Do this before a player connects from outside the home network. Run the
commands in configure mode on the EdgeRouter.

```sh
configure
set port-forward rule 4 description minecraft
set port-forward rule 4 forward-to address 10.42.0.12
set port-forward rule 4 forward-to port 25565
set port-forward rule 4 original-port 25565
set port-forward rule 4 protocol tcp
commit-confirm 5
confirm
save
exit
```

Do not skip `confirm`. If the router does not get `confirm` within 5 minutes,
it restarts.

## How it works

- **Image:** `itzg/minecraft-server` installs the 26.4 server on each start
  when it is not in `data/`. It starts the server with Aikar's flags and
  8 GB of memory.
- **Datapacks:** five Vanilla Tweaks datapacks are mounted read-only into the
  world's `datapacks` directory:

  | Datapack | Change |
  | --- | --- |
  | AFK Display | A player who does not move for 5 minutes has a grey name |
  | Anti Enderman Grief | Endermen do not pick up blocks |
  | Classic Fishing Loot | Fishing gives the loot it gave before 1.16 |
  | Double Shulker Shells | Each shulker drops two shells |
  | Dragon Drops | The Ender Dragon drops a dragon egg and an elytra |

- **Whitelist and operator:** the image writes `whitelist.json` and `ops.json`
  on each start. `DistroByte` is the only operator.
- **Sleep:** one sleeping player skips the night. The rule is
  `minecraft:players_sleeping_percentage`, because rule names are namespaced
  in 26.4.
- **Data:** `data/` holds the world, the server jar and the configuration.
  Back up `data/world`.
- **Start at boot:** `restart: unless-stopped` starts the container when
  Docker starts, so the server comes back after archdesktop restarts.

## Changes

- **New Minecraft version:** change `VERSION`, and the datapacks in
  `fetch-datapacks.sh`. A newer server changes the world's format, and the
  world does not open on the older version after that.
- **More or other datapacks:** change the list in `fetch-datapacks.sh`, and
  the mounts in `docker-compose.yml`.
- **A server-side mod:** set `TYPE: FABRIC` and name the mod in
  `MODRINTH_PROJECTS`. The image then installs Fabric 26.4.
