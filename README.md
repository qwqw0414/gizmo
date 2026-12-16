# Gizmo

A pet drone that follows you around. Fuel it and research upgrades from its window: it fights, builds, repairs, scouts, lights the night and even moves or deletes resource patches.

- Factorio 2.1
- Space Age: optional. With it, Gizmo gets the Gleba fruit effects and the tesla beam.

![Gizmo drone](screenshots/drone.png)

![Gizmo window](screenshots/window.png)

## Usage

- Every player gets a Gizmo that appears next to them and follows them.
- Click Gizmo to open its window. From left to right: your inventory, the drone, and the drone research panel.
- The "Open or close Gizmo window" key in Settings > Controls toggles the window from anywhere. It has no key until you bind one.
- If you keep opening the window by accident, turn off "Open window by clicking Gizmo" in Settings > Mod settings > Per player; then only the key opens it, and Gizmo flies out from under your cursor when you hover it, so your click reaches what is behind it.
- The switch at the top turns the whole drone on or off. Switched off, it only follows you and burns no fuel.
- Pick Gizmo's look under "Drone custom" at the bottom of the drone research panel (1-1 to 4, default 1-2). Each drone keeps its own look, and a change shows at once.

## Drone custom

![The eight drone looks](screenshots/looks.png)

| Look | Description |
|---|---|
| 1-1, 1-2, 1-3 | The type 1 airframe in three colours (1-2 is the default) |
| 2-1, 2-2, 2-3 | The type 2 airframe in three colours |
| 3 | The type 3 airframe |
| 4 | The bat drone used up to 1.0.7 |

Every look turns in 16 directions. Powered, its fans spin; switched off or out of fuel, its lights go dark and its fans stop. A look only changes the picture, not how the drone performs.

## Drone panel

| Section | Contents |
|---|---|
| Airframe | Chemical fuel slots with a fuel bar, and module slots (speed, efficiency) |
| Combat | Attack switch, target priority list, ignore unlisted enemies |
| Support | Auto construction, auto repair, light and scanner switches, Geo shifter tools |

Gizmo burns a little fuel even while idle (one coal lasts about 2 minutes) and more for attacking, building and resource work. Speed modules make attacks and construction faster but burn more fuel; efficiency modules save fuel. Out of fuel, a fuel warning icon blinks over Gizmo, as on a car, and it stops working.

## Drone research

| Research | Cost | Effect |
|---|---|---|
| Prism cannon | 100 steel plates | The destroyer's laser attack, electric damage no biter resists |
| Lumen lamp | 10 electronic circuits | Lights up the drone's surroundings after dark |
| Lumen lamp Mk2 | 10 advanced circuits | 1.5x brighter and wider light (needs Lumen lamp) |
| Sentinel scanner | 50 electronic circuits | Charts the map 96 tiles around every 2 seconds |
| Architect core | 100 electronic circuits | Builds, deconstructs and upgrades within 15 tiles |
| Repair arm | 100 electronic circuits | Repairs nearby buildings on fuel, no repair packs needed |
| Expansion socket Mk1 | 100 advanced circuits | 2 module slots |
| Expansion socket Mk2 | 100 processing units | 2 more module slots (needs Mk1) |
| Geo shifter | 1000 processing units | Moves and deletes resources |
| Isotope reactor | 100 uranium-235 | Runs without fuel, forever |

## Combat

Gizmo's only weapon is the Prism cannon, a laser. It needs no ammo: every shot is paid in fuel, and the beam leaves from the middle of the drone. The vanilla laser weapons damage and laser shooting speed research apply.

| Weapon | Damage | Shots per second | Range | Fuel per shot |
|---|---|---|---|---|
| Prism cannon | 30 electric | 4 | 20 | 400 kJ |

## Geo shifter

- **Move resources**: drag over resources, then click where they go. R rotates, Q cancels. On the same resource the amounts add up; another resource blocks the move. Resources cannot be moved to another planet.
- **Delete resources**: removes the resources in the dragged area.
- Every resource tile costs fuel. When the work is done, Gizmo spins once and zaps the work area with a beam.
