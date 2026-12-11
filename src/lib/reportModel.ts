// The shape every printable register shares. Both the Utility reports and the Student &
// Attendance reports are worked out in the browser into this one model, so a single sheet
// component draws the paper and a single CSV writer produces the spreadsheet. Keeping the
// shape in one place is what stops the printed page and the downloaded file drifting apart.

export type ReportSection = {
  title?: string;
  head: string[];
  rows: (string | number)[][];
  foot?: (string | number)[];
};

export type ReportKpis = { label: string; value: string }[];

export type ReportModel = {
  title: string;
  subtitle: string;
  filters: string[];
  kpis: ReportKpis;
  sections: ReportSection[];
  notes: string[];
};

// A file name built from the report id and what the filters narrowed it to, so two
// downloads of the same report never overwrite one another silently.
export function reportFileName(prefix: string, id: string, model: ReportModel): string {
  const scope = model.subtitle.replace(/[^A-Za-z0-9]+/g, '-').replace(/^-|-$/g, '').toLowerCase();
  return `${prefix}-${id}-${scope}.csv`;
}

// One row per line, with the report heading and filters repeated at the top so a
// spreadsheet opened on its own still says what it is.
export function reportCsv(model: ReportModel): string {
  const escape = (value: string | number) => {
    const text = String(value ?? '');
    return /[",\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
  };
  const text = (value: string | number) => String(value ?? '');
  const lines: string[][] = [
    [model.title],
    [model.subtitle],
    model.filters.map(text),
    [],
    ['Summary'],
    ...model.kpis.map((kpi) => [kpi.label, kpi.value]),
    [],
  ];
  for (const section of model.sections) {
    if (section.title) lines.push([section.title]);
    lines.push(section.head.map(text));
    for (const row of section.rows) lines.push(row.map(text));
    if (section.foot) lines.push(section.foot.map(text));
    lines.push([]);
  }
  if (model.notes.length) {
    lines.push(['Notes']);
    for (const note of model.notes) lines.push([note]);
  }
  return lines.map((row) => row.map(escape).join(',')).join('\n');
}
