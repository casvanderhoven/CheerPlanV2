# CheerPlan

CheerPlan is an iPhone app for people who cheer at a race. It shows where to stand, when to leave and how to get there.

- `CheerPlanKit`: all calculations, without screens. Course, streets, routes, closed roads, plan and race day.
- `App`: the iPhone app (SwiftUI, iOS 18 or newer) and the lock screen activity.

## Build

```sh
xcodegen generate --spec App/project.yml --project App
open App/CheerPlan.xcodeproj
```

The app ID is in one place: `APP_ID` in `App/project.yml`.

## Test

```sh
cd CheerPlanKit && swift test
```

## Data

Streets come from OpenStreetMap (© OpenStreetMap contributors, ODbL) through the Overpass service. The streets of the example race come from the Overture Maps Foundation.

Official road closures in the Netherlands come from NDW (Nationaal Dataportaal Wegverkeer, open data, CC0). The iPhone reads the files directly from opendata.ndw.nu.

The app is in English and Dutch. Each text is in the code as `t("English", "Nederlands")`.
