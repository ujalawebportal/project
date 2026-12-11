import { useCallback, useEffect, useMemo, useState } from 'react';
import { CircleAlert as AlertCircle, Download, Info, Printer, RefreshCw } from 'lucide-react';
import {
  EMPTY_STUDENT_REPORT_FILTERS,
  fetchStudentReportBundle,
  type StudentReportBundle,
  type StudentReportFilters,
} from '@/lib/studentReportData';
import {
  STUDENT_REPORT_CARDS,
  STUDENT_REPORT_GROUPS,
  buildStudentReport,
  studentReportCsv,
  studentReportFileName,
  type StudentReportCard,
  type StudentReportId,
} from '@/lib/studentReports';
import { ReportPreview } from '@/components/ReportPreview';
import { downloadCsv } from '@/lib/fees';
import { MONTH_NAMES } from '@/lib/attendance';
import { useClassOptions, useClassSections } from '@/lib/classSections';

// The filter bar narrows all seventeen reports at once. Anything left blank means "no
// narrowing", so an office user can open a report with nothing set and see the whole school.
export function StudentReportsTab({ onToast, canExport = true, canPrint = true }: { onToast: (message: string) => void; canExport?: boolean; canPrint?: boolean }) {
  const schoolClasses = useClassOptions();
  const [bundle, setBundle] = useState<StudentReportBundle | null>(null);
  const [loading, setLoading] = useState(true);
  const [filters, setFilters] = useState<StudentReportFilters>(EMPTY_STUDENT_REPORT_FILTERS);
  const [openId, setOpenId] = useState<StudentReportId | null>(null);

  // Only the sections that belong to the chosen class are offered. With no class chosen the
  // dropdown falls back to every section in the school, so a section can still be reported
  // on across classes. The section is cleared whenever the class changes, so a stale
  // section can never narrow a report to nothing.
  const { sectionsFor, allSections } = useClassSections();
  const sectionOptions = filters.className ? sectionsFor(filters.className) : allSections;

  const load = useCallback(async () => {
    setLoading(true);
    const loaded = await fetchStudentReportBundle();
    setBundle(loaded);
    if (loaded.error) onToast(loaded.error);
    setLoading(false);
  }, [onToast]);

  useEffect(() => { void load(); }, [load]);

  const openCard = useMemo(
    () => STUDENT_REPORT_CARDS.find((card) => card.id === openId) ?? null,
    [openId],
  );

  const model = useMemo(
    () => (openCard && bundle ? buildStudentReport(openCard.id, bundle, filters) : null),
    [openCard, bundle, filters],
  );

  const exportCsv = (card: StudentReportCard) => {
    if (!bundle) return;
    const built = buildStudentReport(card.id, bundle, filters);
    downloadCsv(studentReportFileName(card.id, built), studentReportCsv(built));
    onToast('The report was exported as a CSV file.');
  };

  // The month and year lists are taken from the attendance that actually exists, so the
  // period filter can only offer months the school has marks for.
  const yearOptions = useMemo(() => {
    const years = new Set<string>([String(new Date().getFullYear())]);
    for (const mark of bundle?.attendance ?? []) {
      const year = (mark.attendance_date ?? '').slice(0, 4);
      if (year) years.add(year);
    }
    return Array.from(years).sort((a, b) => b.localeCompare(a));
  }, [bundle]);

  const filterActive = Boolean(
    filters.className || filters.sectionName || filters.dateFrom || filters.dateTo
    || filters.admFrom || filters.admTo || filters.month || filters.year,
  );

  const setFilter = (patch: Partial<StudentReportFilters>) =>
    setFilters((current) => ({ ...current, ...patch }));

  const activeStudents = (bundle?.students ?? []).filter((student) => student.status === 'active').length;

  const filterBar = (
    <div className="report-filter-bar">
      <label className="control-field">Class
        <select
          value={filters.className}
          onChange={(event) => setFilter({ className: event.target.value, sectionName: '' })}
        >
          <option value="">All classes</option>
          {schoolClasses.map((option) => <option key={option} value={option}>{option}</option>)}
        </select>
      </label>

      <label className="control-field">Section
        <select value={filters.sectionName} onChange={(event) => setFilter({ sectionName: event.target.value })}>
          <option value="">All sections</option>
          {sectionOptions.map((option) => <option key={option} value={option}>{option}</option>)}
        </select>
      </label>

      <label className="control-field">Date from
        <input type="date" value={filters.dateFrom} onChange={(event) => setFilter({ dateFrom: event.target.value })} />
      </label>

      <label className="control-field">Date to
        <input type="date" value={filters.dateTo} onChange={(event) => setFilter({ dateTo: event.target.value })} />
      </label>

      <label className="control-field">Adm no. from
        <input
          type="text"
          inputMode="numeric"
          placeholder="e.g. 1001"
          value={filters.admFrom}
          onChange={(event) => setFilter({ admFrom: event.target.value })}
        />
      </label>

      <label className="control-field">Adm no. to
        <input
          type="text"
          inputMode="numeric"
          placeholder="e.g. 2000"
          value={filters.admTo}
          onChange={(event) => setFilter({ admTo: event.target.value })}
        />
      </label>

      <label className="control-field">Month
        <select value={filters.month} onChange={(event) => setFilter({ month: event.target.value })}>
          <option value="">All months</option>
          {MONTH_NAMES.map((name, index) => (
            <option key={name} value={String(index + 1)}>{name}</option>
          ))}
        </select>
      </label>

      <label className="control-field">Year
        <select value={filters.year} onChange={(event) => setFilter({ year: event.target.value })}>
          <option value="">All years</option>
          {yearOptions.map((year) => <option key={year} value={year}>{year}</option>)}
        </select>
      </label>

      <div className="report-filter-actions">
        <button type="button" className="secondary-button" onClick={() => void load()} disabled={loading}>
          <RefreshCw size={14} /> Refresh data
        </button>
        <button
          type="button"
          className="text-button"
          onClick={() => setFilters(EMPTY_STUDENT_REPORT_FILTERS)}
          disabled={!filterActive}
        >
          Clear filters
        </button>
      </div>

      <span className="report-filter-hint">
        {filters.className && sectionOptions.length === 0
          ? `No section is set up for ${filters.className} yet, so the section filter only offers “All sections”.`
          : 'The class, section and admission number filters apply to the student registers; the date, month and year filters apply to the attendance and date-wise reports.'}
      </span>
    </div>
  );

  return (
    <div className="fee-card util-reports">
      <div className="fee-card-head">
        <div>
          <span className="eyebrow">Student records</span>
          <h2>Student &amp; attendance reports</h2>
        </div>
      </div>

      {loading && !bundle && <p className="fee-empty">Loading report data…</p>}

      {bundle?.error && <div className="fee-alert"><AlertCircle size={16} /><span>{bundle.error}</span></div>}

      {bundle && !bundle.error && (
        <>
          <div className="util-report-desk">
            <header className="util-report-desk-head">
              <div>
                <span className="eyebrow">Printable registers</span>
                <h2>Eighteen reports, ready for the printer</h2>
                <p>
                  Set the filters, then open a report to check it on screen before printing it on the school letterhead or
                  exporting it as a spreadsheet. Every sheet is A4 and carries the filters it was printed with.
                </p>
              </div>
            </header>

            {filterBar}

            {STUDENT_REPORT_GROUPS.map((group) => {
              const groupCards = STUDENT_REPORT_CARDS.filter((card) => card.group === group.id);
              return (
                <section key={group.id} className="exam-report-group">
                  <header className="report-category-head">
                    <h3>{group.label}</h3>
                    <p>{group.hint}</p>
                  </header>
                  <div className="report-grid">
                    {groupCards.map((card) => {
                      const Icon = card.icon;
                      return (
                        <div key={card.id} className="panel report-card report-card-action exam-report-card">
                          <div className="report-card-icon"><Icon size={20} /></div>
                          <div className="report-card-copy">
                            <strong>{card.title}</strong>
                            <p>{card.hint}</p>
                            <span className="exam-report-paper">{card.paper}</span>
                            <div className="exam-marks-actions">
                              {canPrint && (
                                <button
                                  type="button"
                                  className="secondary-button"
                                  onClick={() => setOpenId(card.id)}
                                  disabled={loading}
                                >
                                  <Printer size={14} /> Preview &amp; Print A4
                                </button>
                              )}
                              {canExport && (
                                <button
                                  type="button"
                                  className="text-button"
                                  onClick={() => exportCsv(card)}
                                  disabled={loading}
                                >
                                  <Download size={14} /> Export CSV
                                </button>
                              )}
                            </div>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </section>
              );
            })}

            <p className="cal-hint">
              <Info size={14} />
              {activeStudents} active student{activeStudents === 1 ? '' : 's'} on the roster. The registers are read from the
              student records, the attendance register, the half-day gate pass log and the issued certificate book, so anything
              recorded on those screens appears here straight away. A report is never blank by accident: when nothing matches the
              filters the sheet says so on the paper.
            </p>
          </div>

          {openCard && model && canPrint && (
            <ReportPreview
              model={model}
              landscape={openCard.paper === 'A4 landscape'}
              onClose={() => setOpenId(null)}
              onExportCsv={() => exportCsv(openCard)}
              canExport={canExport}
            />
          )}
        </>
      )}
    </div>
  );
}
