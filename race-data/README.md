# Race data

The data of the race list. Two separate Claude tasks work on it, so that no single task can put a wrong closure in the app.

| Folder or file | What it has | Who writes it |
|---|---|---|
| `races.json` | The list with name, country, date, time zone and distance | Collect task |
| `courses/<id>.gpx` | The course. `docs/list/README.md` has the source and the year | Cas |
| `found/<id>.json` | Closures that the first task found | Collect task |
| `review/<id>.json` | What the second task says about them | Review task |
| `docs/list/` | The files that the app downloads | `PrepareRace`, started by the review task |

`PrepareRace` checks the rules. It puts a closure in `docs/list/` only when `review` has an exact copy of it. If the tasks do not agree, the closure stays out and Cas gets a message. A closure that is already public stays until the review says that the street is open.

## found/<id>.json

    {"checked": "2027-04-01T12:00:00Z",
     "sources": [{"name": "City of Rotterdam", "url": "https://..."}],
     "closed": [{"street": "Coolsingel", "authority": "City of Rotterdam", "reason": "event",
                 "from": "2027-04-11T06:00:00Z", "until": "2027-04-11T18:00:00Z",
                 "modes": ["drive"], "url": "https://...", "quote": "The words on the page"}]}

- `street` is the name on OpenStreetMap. `reason` is `event`, `roadworks`, `accident` or `other`.
- All times are UTC. Leave out `until` when the page has no end time.
- Is only one part closed? Add the two side streets: `"between": ["Stratheden Road", "Prince Charles Road"]`.
- Does the area have more streets with this name? Add a street that meets the correct one: `"near": "The Mall"`. `PrepareRace` refuses a name that is in more than one place.
- Leave out `modes` when the street is closed for cars and bicycles. A closed street stays open on foot.
- `url` must be one of the `sources`.

## review/<id>.json

    {"reviewed": "2027-04-01T13:00:00Z",
     "agreed": [an exact copy of each correct closure from found/<id>.json],
     "doubts": [{"street": "Blaak", "why": "The page says 12 April"}],
     "opened": ["A street that was closed in an earlier version and is open according to the page"]}
