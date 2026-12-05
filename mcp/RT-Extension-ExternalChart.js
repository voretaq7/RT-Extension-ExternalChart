// MCP tools for RT::Extension::ExternalChart, for mcp-server-rt's extension
// tools (RT_EXTENSION_TOOLS). They call the extension's REST2 endpoints, so
// RT needs RT-Extension-ExternalChart 6.0.2 or later. Not installed into RT:
// copy this file into the server's extension tools directory.
'use strict';

const notInstalled = e => {
  if (/ failed: 404 /.test(e.message) && /^externalcharts /.test(e.message)) {
    throw new Error('External charts are not available: RT needs RT-Extension-ExternalChart 6.0.2 or later.');
  }
  throw e;
};

// The chart's own parameters; the extension refuses them as filter names.
const RESERVED = /^(?:chart|start|end)$/i;

module.exports = {
  instructions:
    'EXTERNAL CHARTS: RTX_ExternalChart_list_charts lists the dashboard charts of data from ' +
    'external databases that this user may see, with each chart\'s title, notes and filters. Call it ' +
    'before RTX_ExternalChart_get_chart, and use only the filter names and option keys it lists. ' +
    'Use each chart\'s title and notes to choose the chart and to interpret its numbers ' +
    '(what is counted, units, which date the period applies to, caveats). ' +
    'Always give get_chart the period you mean, start and end. ' +
    'Chart data is numbers from the business\'s own databases: report what it says (totals, ' +
    'trends, the largest items, a table) and never fill in periods or values it does not contain.',

  tools: [
    {
      name: 'RTX_ExternalChart_list_charts',
      description:
        'List the external-database charts (RT::Extension::ExternalChart) this user may see. ' +
        'Each has a name; title and notes when the chart has them (notes: what the chart measures, ' +
        'its units and caveats, written by the RT administrator); and its filters: name, label, ' +
        'default, and options (key, label).',
      annotations: { readOnlyHint: true },
      inputSchema: { type: 'object', properties: {} },
      handler: (args, rt) => rt.rest('GET', 'externalcharts').catch(notInstalled),
    },
    {
      name: 'RTX_ExternalChart_get_chart',
      description:
        "Get an external-database chart's data for a period (start and end are required). Returns: chart, start, end, filters (the " +
        'choices used); labels (the x axis, e.g. months); layout (rank, series or values: what the datasets are); ' +
        'datasets, each with a label and data (one ' +
        'number per label). In a ranked chart the datasets are ranks (#1, #2, ...) with names (which ' +
        'item each number belongs to, per label), and a dataset with other: true holds everything ' +
        'outside the top ranks; in a values chart other_index (optional) is the label that holds everything ' +
        'matching "other". warnings (optional) are notes about the chart\'s definition. ' +
        'descriptions (optional) is hover text per value; axis "right" marks a ' +
        'second value axis (e.g. a percentage). lines are reference lines (label, value), e.g. an ' +
        'average or a target. An error comes back as "<status> <message>": 400 a bad date or filter ' +
        'choice, 403 not allowed, 404 no such chart.',
      annotations: { readOnlyHint: true },
      inputSchema: {
        type: 'object',
        properties: {
          name: { type: 'string', description: 'The chart name, from RTX_ExternalChart_list_charts' },
          start: { type: 'string', description: "First day, YYYY-MM-DD. Dates are in the RT user's time zone." },
          end: { type: 'string', description: "Last day, YYYY-MM-DD (e.g. today's date). Dates are in the RT user's time zone." },
          filters: {
            type: 'object',
            description: 'Filter choices, e.g. {"division": "div1"}: names and option keys from the list. ' +
              'Leave one out for its default. The period is set with start and end, not here.',
            additionalProperties: { type: 'string' },
          },
        },
        required: ['name', 'start', 'end'],
      },
      handler: (args, rt) => {
        // Required here though RT has defaults: the period asked about is always explicit.
        const missing = ['start', 'end'].filter(k => typeof args[k] !== 'string' || !args[k].trim());
        if (missing.length) throw new Error(`Missing ${missing.join(' and ')}: give the period as start and end (YYYY-MM-DD).`);
        const filters = args.filters || {};
        const bad = Object.keys(filters).filter(k => RESERVED.test(k));
        if (bad.length) {
          throw new Error(`Invalid filter: ${bad.join(', ')}. Chart, Start and End are not filters; set the period with start and end.`);
        }
        const params = { ...filters, Start: args.start, End: args.end };
        return rt.rest('GET', `externalchart/${encodeURIComponent(args.name)}`, params);
      },
    },
  ],
};
