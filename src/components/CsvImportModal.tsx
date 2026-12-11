import { useRef, useState, type ChangeEvent } from 'react';
import { Check, FileDown, Loader2, Upload, X } from 'lucide-react';
import { toCsv, downloadCsv } from '@/lib/fees';

export type CsvColumn = {
  key: string;
  label: string;
  required?: boolean;
};

export type CsvImportConfig = {
  title: string;
  columns: CsvColumn[];
  sampleRows: (string | number | null)[][];
  templateFilename: string;
  rowToPayload: (row: Record<string, string>) => Record<string, unknown>;
  insertOne: (payload: Record<string, unknown>) => Promise<{ error: string | null }>;
};

type ParsedRow = {
  index: number;
  values: Record<string, string>;
  errors: string[];
};

function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let current: string[] = [];
  let field = '';
  let inQuotes = false;
  for (let i = 0; i < text.length; i += 1) {
    const char = text[i];
    if (inQuotes) {
      if (char === '"') {
        if (text[i + 1] === '"') { field += '"'; i += 1; }
        else inQuotes = false;
      } else field += char;
    } else if (char === '"') inQuotes = true;
    else if (char === ',') { current.push(field); field = ''; }
    else if (char === '\n') { current.push(field); rows.push(current); current = []; field = ''; }
    else if (char === '\r') { /* skip */ }
    else field += char;
  }
  if (field || current.length) { current.push(field); rows.push(current); }
  return rows.filter((row) => row.some((cell) => cell.trim() !== ''));
}

function validateRow(values: Record<string, string>, columns: CsvColumn[]): string[] {
  const errors: string[] = [];
  for (const col of columns) {
    if (col.required && !values[col.key]?.trim()) {
      errors.push(`${col.label} is required`);
    }
  }
  return errors;
}

export function CsvImportModal({ config, onClose, onToast }: {
  config: CsvImportConfig;
  onClose: () => void;
  onToast: (message: string) => void;
}) {
  const [rows, setRows] = useState<ParsedRow[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState<{ success: number; failed: number } | null>(null);
  const fileRef = useRef<HTMLInputElement>(null);

  const downloadTemplate = () => {
    const header = config.columns.map((col) => col.label);
    const csv = toCsv([header, ...config.sampleRows]);
    downloadCsv(config.templateFilename, csv);
  };

  const handleFile = (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      const text = String(reader.result ?? '');
      const data = parseCsv(text);
      if (data.length < 2) {
        onToast('The CSV needs a header row and at least one data row.');
        return;
      }
      const headerRow = data[0].map((cell) => cell.trim());
      const keyForLabel = new Map(config.columns.map((col) => [col.label.toLowerCase(), col.key]));
      const indices: Record<string, number> = {};
      headerRow.forEach((label, i) => {
        const key = keyForLabel.get(label.toLowerCase());
        if (key) indices[key] = i;
      });
      const missingHeaders = config.columns.filter((col) => col.required && indices[col.key] === undefined);
      if (missingHeaders.length > 0) {
        onToast(`Missing required columns: ${missingHeaders.map((col) => col.label).join(', ')}`);
        return;
      }
      const parsed: ParsedRow[] = data.slice(1).map((cells, index) => {
        const values: Record<string, string> = {};
        for (const col of config.columns) {
          const idx = indices[col.key];
          values[col.key] = idx !== undefined ? (cells[idx] ?? '').trim() : '';
        }
        return { index: index + 1, values, errors: validateRow(values, config.columns) };
      });
      setRows(parsed);
      setDone(null);
    };
    reader.readAsText(file);
    event.target.value = '';
  };

  const validRows = rows?.filter((row) => row.errors.length === 0) ?? [];
  const invalidRows = rows?.filter((row) => row.errors.length > 0) ?? [];

  const runImport = async () => {
    if (validRows.length === 0) return;
    setBusy(true);
    let success = 0;
    let failed = 0;
    for (const row of validRows) {
      const payload = config.rowToPayload(row.values);
      const { error } = await config.insertOne(payload);
      if (error) { failed += 1; row.errors.push(error); }
      else success += 1;
    }
    setBusy(false);
    setDone({ success, failed });
    if (failed === 0) onToast(`${success} record${success === 1 ? '' : 's'} imported successfully.`);
    else onToast(`${success} imported, ${failed} failed.`);
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal csv-import-modal" onClick={(e) => e.stopPropagation()}>
        <div className="notice-preview-top">
          <span className="eyebrow"><Upload size={14} /> {config.title}</span>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <div className="mt-4 flex flex-wrap items-center gap-3">
          <button type="button" className="secondary-button" onClick={downloadTemplate}>
            <FileDown size={15} /> Download sample template
          </button>
          <button type="button" className="secondary-button" onClick={() => fileRef.current?.click()}>
            <Upload size={15} /> Choose CSV file
          </button>
          <input ref={fileRef} type="file" accept=".csv,text/csv" onChange={handleFile} style={{ display: 'none' }} />
        </div>

        {rows && (
          <div className="mt-4">
            <div className="csv-import-summary">
              <span className="csv-stat ok">{validRows.length} valid</span>
              {invalidRows.length > 0 && <span className="csv-stat err">{invalidRows.length} with errors</span>}
              <span className="csv-stat">{rows.length} total</span>
            </div>

            <div className="csv-import-table-wrap">
              <table className="csv-import-table">
                <thead>
                  <tr>
                    <th>#</th>
                    {config.columns.map((col) => (
                      <th key={col.key}>{col.label}{col.required && ' *'}</th>
                    ))}
                    <th>Issues</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((row) => (
                    <tr key={row.index} className={row.errors.length > 0 ? 'row-error' : ''}>
                      <td className="csv-row-num">{row.index}</td>
                      {config.columns.map((col) => (
                        <td key={col.key}>{row.values[col.key] || '—'}</td>
                      ))}
                      <td className="csv-issues">
                        {row.errors.length > 0 ? (
                          <span className="csv-issues-list">{row.errors.join('; ')}</span>
                        ) : <Check size={14} className="text-emerald-600" />}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            {done && (
              <div className={`csv-import-result ${done.failed > 0 ? 'has-errors' : ''}`}>
                <Check size={16} /> {done.success} imported{done.failed > 0 ? `, ${done.failed} failed` : ''}
              </div>
            )}
          </div>
        )}

        <div className="notice-preview-actions mt-4">
          <button type="button" className="secondary-button" onClick={onClose}>Close</button>
          {validRows.length > 0 && !done && (
            <button type="button" className="primary-button" onClick={() => void runImport()} disabled={busy}>
              {busy ? <Loader2 size={16} className="auth-spinner" /> : <Upload size={16} />}
              Import {validRows.length} record{validRows.length === 1 ? '' : 's'}
            </button>
          )}
        </div>
      </section>
    </div>
  );
}
