import { useCallback, useEffect, useState } from 'react';
import { Printer } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import type { InformationRecord } from '@/lib/schoolTypes';
import { InformationRecords, type InformationDraft } from '@/components/InformationRecords';
import { useAuth } from '@/lib/auth';
import { isCounterRole } from '@/lib/access';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { usePrintSheet } from '@/lib/usePrintSheet';

const recordColumns = 'id, information_type, notes, updated_at';

export function OtherInformation({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  // Saved school notes are locked for the counter roles: they may read and print them,
  // but the wording is the school office's to change.
  const readOnly = isCounterRole(profile?.role);
  const [records, setRecords] = useState<InformationRecord[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [options, setOptions] = useState<string[]>([]);

  const loadRecords = useCallback(async () => {
    setLoading(true);
    const { data, error } = await supabase.from('school_other_information').select(recordColumns).is('student_id', null).order('updated_at', { ascending: false });
    setLoading(false);
    if (error || !data) { setLoadError(true); return; }
    setLoadError(false);
    setRecords(data as InformationRecord[]);
  }, []);

  const loadOptions = useCallback(async () => {
    const { data, error } = await supabase.from('school_admission_options').select('label').eq('category', 'information_type').order('label');
    if (error || !data) { onToast('Information types could not be loaded'); return; }
    setOptions((data as { label: string }[]).map((row) => row.label));
  }, [onToast]);

  useEffect(() => {
    void loadRecords();
    void loadOptions();
  }, [loadRecords, loadOptions]);

  const saveRecord = async (draft: InformationDraft) => {
    if (readOnly) { onToast('Saved information is locked and cannot be changed from here.'); return false; }
    const payload = { information_type: draft.information_type, notes: draft.notes, updated_at: new Date().toISOString() };
    const request = draft.id
      ? supabase.from('school_other_information').update(payload).eq('id', draft.id).select(recordColumns).maybeSingle()
      : supabase.from('school_other_information').insert(payload).select(recordColumns).maybeSingle();
    const { data, error } = await request;
    if (error || !data) { onToast('The information could not be saved. Please try again.'); return false; }
    const saved = data as InformationRecord;
    setRecords((current) => draft.id ? current.map((record) => (record.id === saved.id ? saved : record)) : [saved, ...current]);
    onToast('Information saved');
    return true;
  };

  const deleteRecord = async (id: string) => {
    if (readOnly) { onToast('Saved information is locked and cannot be deleted from here.'); return false; }
    const { error } = await supabase.from('school_other_information').delete().eq('id', id);
    if (error) { onToast('The information could not be deleted. Please try again.'); return false; }
    setRecords((current) => current.filter((record) => record.id !== id));
    onToast('Information deleted');
    return true;
  };

  const printSheet = usePrintSheet(readOnly, (
    <section className="print-only print-admission-sheet" aria-hidden="true">
      <div className="print-sheet-page">
        <header className="print-header">
          <div className="print-header-copy">
            <h1>{SCHOOL_NAME}</h1>
            <p className="print-header-form">Other Information</p>
          </div>
        </header>
        <section className="print-card">
          <h2>Saved entries</h2>
          {records.map((record) => (
            <div className="print-row" key={record.id}>
              <span className="print-row-label">{record.information_type}</span>
              <span className="print-row-value">{record.notes}</span>
            </div>
          ))}
        </section>
      </div>
    </section>
  ));

  return (
    <div className="other-information">
      {readOnly && (
        <div className="module-heading no-print">
          <div>
            <span className="eyebrow">Read only</span>
            <h1>Other Information</h1>
            <p>These entries were saved by the school office and are locked here. Open them on screen or print a copy.</p>
          </div>
          <button type="button" className="secondary-button" onClick={() => window.print()}>
            <Printer size={16} /> Print entries
          </button>
        </div>
      )}
      <InformationRecords
        records={records}
        loading={loading}
        loadError={loadError}
        options={options}
        onOptionsChanged={loadOptions}
        onToast={onToast}
        onSave={saveRecord}
        onDelete={deleteRecord}
        readOnly={readOnly}
      />
      {printSheet}
    </div>
  );
}
