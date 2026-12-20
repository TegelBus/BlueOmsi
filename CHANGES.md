# BlueOmsi changes

What changed in each version of BlueOmsi. The newest version is at the top. These notes are
also the release notes on GitHub and appear in the launcher's update dialog.

(`CHANGELOG.md` is the engine's own changelog from openOMSI.)

How to add to it: write each change under `## Unreleased`. When a release is published, the
release workflow turns that heading into the version number and starts a new, empty
`## Unreleased`.

## Unreleased

## 1.0.7

### New

- **Stop pedestrians**: on foot and on duty, walk up to somebody and press **Ctrl+H**. They
  stand still and wait while you ask questions ("Where are you going?", "Do you have ID on
  you?"), check their ID against the records, search them and arrest them or let them go
  (Ctrl+H again, or *Let go*). Some carry drugs or a knife, some are wanted, and some lie;
  walk more than 30 m away and they go on their way.

- **Real crashes at collision calls**: the two cars of a collision or an injury collision now
  stand where they crashed: knocked off the road at an angle, dented, hazards on. They stay
  until the tow truck takes them or the call is closed.

### Fixes

- **People at calls stay on scene**: a witness, a suspect or a missing person was not put
  down at all when the street was already full of pedestrians (the game's limit on people).
  The police mod's people now always come, and stay until the call is over.

### Fixes

- **Navigator on Aachen (and maps like it)**: where the map's own road network has no way to
  the destination (on Aachen it is in pieces: thousands of roads end without joining the
  next), the route is now found on the network the traffic drives on, which is whole. Calls,
  the station and points tapped on the map get a route again.

## 1.0.6

### Fixes

- **Navigator**: the route search now takes the vehicle at the height of the road under it, so
  a map whose road network sits at another height than the car still finds the roads around
  you. When no route is found, the game log says why (`navigator: no route from ...`).

## 1.0.5

### New look

- **A new face for the game**: the screens in the game use BlueOmsi's own font (Saira, sharp
  and sporty) instead of openOMSI's, and every panel, button and card has its top left and
  bottom right corners cut off, like the launcher.
- **The navigator is a control-room map**: dark blue land, slate blue roads with a bright edge,
  dark houses and a bright blue route; you are the red arrow.
- **A new loading screen**: the BLUEOMSI name large, a flashing light bar along the top, the
  briefing (police tips instead of bus tips), the status and a progress bar in segments. The
  bus photos from openOMSI's community are gone; the map's own pictures, in blue, or none.

### Fixes

- **The navigator always finds a route**, whatever vehicle you drive and on every map: where
  the strict search finds no way (roads on the map that do not quite meet at a junction, a
  destination behind you on a one-way street), a second, more forgiving search turns round
  and steps over small gaps between roads. Calls, the station and points you tap on the map
  all get a route again.

## 1.0.4

### New

- **Talk to drivers and people at calls**: *Ask a question* in the panel ("Have you had anything
  to drink today?", "Is this your car?", "Anything in the car I should know about?"). How they
  answer depends on what is really going on, and their mood shows. Somebody with something to
  hide may lie: when the breath test or the search proves it, the answer turns red.
- **Ticket book**: *Write a ticket* opens a list of offences with the fine and the points
  (speeding, red light, phone at the wheel, seat belt, tailgating, TÜV, licence, insurance).
  The driver reacts to every ticket.
- **Handcuffs and the station**: an arrested suspect is cuffed and put in the back of your car.
  The navigator takes you to the police station; stop there to book them in for extra points.

### Changes

- **No more Dutch**: names, towns and number plates are German now (for example `B-KL 1234`),
  fines follow the German catalogue, and the launcher, the game and the installer are offered
  in English or German (Dutch is gone from the language lists).

## 1.0.3

### New

- **Force a call**: press **Ctrl+N** while on duty and dispatch gives you a call right away.
  In the panel, **Force a call** does the same, and **Choose a call** opens a list of all 19
  calls so you can pick one.

### Fixes

- **A driver you order out stays out**: they used to vanish after about ten seconds of
  standing behind their car. Now they stay until you let them go, arrest them or the stop ends.
- People at a call (witnesses, suspects) stay on scene until the call is closed. People
  who are let go walk away first, then disappear.

## 1.0.2

### New

- **Installer**: `BlueOmsi-<version>-windows-x64-setup.exe` puts BlueOmsi in the Start menu
  and, if you want, on the desktop. It needs no administrator rights and adds an uninstaller.
  The zip is still there for anyone who prefers it.
- **BlueOmsi.exe** is now the program you start, with BlueOmsi's own icon.
- **Order the driver out** (**Ctrl+O**) during a traffic stop. The driver gets out on the kerb
  side and stands behind the car. You can search them, arrest them (they walk to your car and
  get in the back; their car is towed away later) or let them go (they get back in and drive off).
- **Six new calls**, 19 in all: burglary in progress, fight, drunk person, abandoned vehicle,
  hit and run (with a witness and an ambulance) and an animal on the road. All calls work on
  every map.
- **Website**: https://tegelbus.github.io/BlueOmsi/

## 1.0.1

### New

- **Shift screen** in the launcher: choose your area, unit, vehicle and shift, then press
  START SHIFT. No more bus lines or timetables.
- **New launcher look**: a precinct terminal with a command bar and a status strip.
- **The navigator routes you** to each call and to the suspect.
- **Backup, ambulances and tow trucks** drive in with lights and siren, and traffic makes way.
- **Pursuits**: now and then a driver does not stop. Box the car in to end the chase.
- **Other units** patrol the streets and talk on the radio.
- **Shift report** when you go off duty, and **ranks** from Cadet to Chief Inspector.
- New calls: missing person (search on foot), road rage, shoplifting, injury collision,
  stolen vehicle (ANPR) and DUI checkpoint.
- The police mod is fully in English.

### Fixes

- Being on foot is recognised again, so papers and breath tests work at the driver's window.
- Distance to a car is measured to its body, not its centre.

## 1.0.0

- The first BlueOmsi: a police simulator on the openOMSI engine with its own launcher, a
  blue-on-black look and the police mod (duty, calls, traffic stops, plate and licence
  checks, breath tests, speed gun, priority, backup).
