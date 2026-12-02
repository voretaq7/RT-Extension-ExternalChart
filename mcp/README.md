# RT::Extension::ExternalChart MCP tools

`mcp/RT-Extension-ExternalChart.js` gives an AI assistant the charts
through Best Practical's [mcp-server-rt](https://github.com/bestpractical/mcp-server-rt),
using its REST2 endpoints (see "REST2 API" in the main README). It needs a version of mcp-server-rt that
loads extension tools from a directory (`RT_EXTENSION_TOOLS`). It is not
installed into RT: copy it into that directory.

    cp mcp/RT-Extension-ExternalChart.js /path/to/extension-tools/
    # run mcp-server-rt with RT_URL, RT_TOKEN and
    # RT_EXTENSION_TOOLS=/path/to/extension-tools

**`RTX_ExternalChart_list_charts`** (no arguments): the charts the token's
user may see, with their titles, notes and filters, as
`GET /REST/2.0/externalcharts`.

**`RTX_ExternalChart_get_chart`**: a chart's data, as
`GET /REST/2.0/externalchart/NAME`.

| Argument  | |
|-----------|---|
| `name`    | The chart (required) |
| `start`   | First day, `YYYY-MM-DD` (required) |
| `end`     | Last day, `YYYY-MM-DD` (required) |
| `filters` | Filter choices, e.g. `{"division": "div1"}`; one left out uses its default |

`start` and `end` are required for MCP: although the extension has defaults
(the trailing year), the AI assistant always states the period it is looking
at, and the answer can't silently change as "today" moves. A call without
them is an error, not a request for the default period.

`Chart`, `Start` and `End` are not filters (the configuration check refuses
them as filter names), so in `filters` they are an error rather than a
way to set the period.

Both tools are read-only and return JSON, as mcp-server-rt's own tools do.
An error (a bad date or filter choice, an unknown chart, `allow` refused)
comes back as an error result, `externalchart/NAME failed: <status>
<message>`. The tools add a few lines to the server's instructions: list
the charts first, use only the filters listed, always give the period,
use each chart's title and notes to choose it and read its numbers, and
report only what the data contains.

**Give charts `title` and `notes`.** Without them an assistant has only the
chart's name and filter labels to go on. `notes` (see "Configuration" in
the main README) should say what is counted and in what units, which date
the period applies to, what the series and "other" are, and any caveats.
The assistant reads them as part of its instructions.

Everything runs as the user of the server's `RT_TOKEN`, so an MCP client
sees every chart that user can see. Use a token of a dedicated RT user
(see Security in the main README).

