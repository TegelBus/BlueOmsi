# BlueOmsi

**BlueOmsi** is an independent fork of [openOMSI](https://github.com/openOMSI-org/openOMSI)
that adds police and emergency-service gameplay: a control room with calls at real streets,
traffic stops, a speed laser, accidents, breakdowns and roadworks on the road.
It is **not** an official openOMSI release and is not endorsed by the openOMSI project.

BlueOmsi is een onafhankelijke fork van openOMSI met politie- en hulpdienstgameplay:
een meldkamer met meldingen op echte straten, staandehoudingen, een lasergun, ongevallen,
pech en wegwerkzaamheden. Het is géén officiële openOMSI-versie.

## What BlueOmsi adds

* **Engine:** `traffic.pull_over(id)`, `traffic.release(id)` and `traffic.stop_state(id)` for
  plugins: an AI car brakes to a stop, puts its hazards on and stands until released
  (`crates/omsi-sim/src/ai_traffic/double_park.rs`).
* **The police mod** (`plugins/politie`): go on duty, take calls from the control room,
  stop and check cars, measure speeds, hand out fines and make arrests. Calls put cars,
  warning triangles, pylons and flashing blue lights on the road.
* Its own name, logo, launcher identity and update channel (signed with BlueOmsi's own key).

Traffic making way for a vehicle with lights and siren was already in openOMSI: a vehicle
whose script sets `TrafficPriority` above 0.5 gets a corridor.

## Keys of the police mod

| Key | Does |
| --- | --- |
| Ctrl+D | on / off duty |
| Ctrl+P | the control-room panel on / off |
| F10 | give the panel the mouse (to click its buttons) |
| Ctrl+A | accept the call offered |
| Ctrl+S | stop the car ahead of you |
| Ctrl+L | laser: the speed of the car ahead |
| Ctrl+R | let the stopped car go |

Plugins are off on a fresh install: in the launcher, **Settings → General**, switch off
**Disable plugins**.

## Building

As openOMSI: see [docs/BUILDING.md](docs/BUILDING.md). The workflow
`.github/workflows/blueomsi.yml` builds Windows x64 with the launcher on GitHub Actions.

## Licence

BlueOmsi, like openOMSI, is licensed under the [GNU AGPL v3 only](LICENSE). The original
openOMSI README is kept as [README-openOMSI.md](README-openOMSI.md); see also
[NOTICE.md](NOTICE.md), [CONTRIBUTORS.md](CONTRIBUTORS.md) and [TRADEMARKS.md](TRADEMARKS.md).
"openOMSI" is used here only to say truthfully where BlueOmsi comes from.
