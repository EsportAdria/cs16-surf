# Surf for CS 1.6

Surf for CS 1.6 community servers run from a 5Stack panel. One AMX Mod X plugin that needs ReHLDS, ReGameDLL and ReAPI, which the CS 1.6 game server image of a 5Stack panel brings.

- Players respawn at once, take no damage and pass through each other. A pit sends them back to the start.
- Timer with a clock and the best times of the map. It uses the map's own start and finish buttons, or a start and a finish an admin placed.
- Checkpoints for practice. Loading one ends the timed run, and the timer works again after `/r`.

Commands in chat: `/r` start again, `/cp` and `/tp` save and load a checkpoint, `/top` best times, `/pb` your best, `/stop`, `/clock`, `/surf` help.

Admins with the `h` flag place the start and the finish with `/zones`. From the server console:

- `surf_status`
- `surf_zone <start|finish> <x> <y> <z> <x> <y> <z>`
- `surf_zone_delete <start|finish>`
- `surf_record_delete <place>`

Settings: `addons/amxmodx/configs/surf.json`. Times and placed zones are kept in `addons/amxmodx/data/vault/surf`, zones shipped with the plugin would be in `addons/amxmodx/data/surf/zones`.

Build a release with `scripts/build-release.sh <game server image> <version> <output dir>`. Compiling with `TEST=1` gives bots times and lists the players in `surf_status`; never release that.

## Licence

MIT, see `LICENSE`.
