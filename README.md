# Falciot Core

The code that Falciot Niu (database client) and Falciot Vola (API client) share, as a Swift package.
Only FalciotOpenAPI depends on Yams, for YAML specifications.

| Product | What it does | Used by |
| --- | --- | --- |
| `FalciotUI` | Horizontal workspace tabs, selection, scrolling and the add and close controls | Niu, Vola |
| `FalciotDates` | Reads dates and timestamps, and shows the card with the moment in UTC, in local time and as a timestamp, with copy buttons | Niu, Vola |
| `FalciotBusinessCentral` | Tells Business Central's API families apart, builds OData keys and reads the CSDL catalogue of `$metadata` | Niu, Vola |
| `FalciotOpenAPI` | Swagger 2 and OpenAPI 3 discovery, local references, examples, response schemas and operation reconciliation | Niu, Vola |

Each app finds the date under the pointer its own way (Niu: a grid cell or a BSON value; Vola: a date inside text) and
gives the translations and the relative wording; the shared panel places itself, follows the pointer and copies.

## OpenAPI

Use `OpenAPIParser.operations` for all HTTP methods and `OpenAPIParser.catalog(_:url:)` for the
read-only JSON projection. The latter accepts UTF-8 JSON or YAML up to 16 MB and 5,000 operations.
External references are never fetched. `OpenAPISync.reconcile` tracks local ownership and deletions.
`OpenAPISync.changes` compares endpoint snapshots, including parameters, columns and paging.

## What stays in the apps

Network transports, authentication and credentials. Vola's HTTP client works with the requests and environments of
its editor; Niu's connectors implement Niu's own protocols. Token renewal and paging rules may be shared once both
apps talk to Business Central, with contract tests.

## Working on it

```sh
swift test
```

While a change is being made in the package and an app together, the app's manifest may point at a checkout beside it
(`.package(path: "../falciot-core")`); what an app commits points at a tagged release:

```swift
.package(url: "https://github.com/xjrcode/falciot-core.git", exact: "0.1.0")
```

Each app keeps its `Package.resolved`, so the two can move to a new version at different times. Needs Swift 6.2 or
later and the macOS 26 SDK.

## Next: Business Central in Niu

1. **Connection and catalogue.** A Business Central source in Niu with its environment and company; the discovery of
   `apiRoutes` and the download of `$metadata` shared here behind an async transport each app provides. A cache per
   connection, identity, environment and family, refreshed by hand.
2. **Browsing.** Each API family is a database (`api/v2.0`, `api/acme/books/v1.0`, `ODataV4`), each entity set a
   table; properties and keys become columns, navigation properties the foreign keys a cell can follow (`$expand`).
   `companies` can be read before a company is chosen. Actions are kept apart from tables.
3. **Reading first.** Responses go to Niu's grid without a pretend SQL dialect: `$select`, `$filter`, `$orderby` and
   `$top` built here, `@odata.nextLink` followed as given (its origin checked before credentials go with it),
   cancelling and export.
4. **Editing later.** Editable fields and permissions checked, ETag conflicts detected, a lost reply told apart from a
   confirmed rejection, and no automatic retry of a write whose outcome is unknown. Niu's mass editing, Review
   Changes and Change History then come with it.

## Licence

Apache License 2.0. See [LICENSE](LICENSE).
