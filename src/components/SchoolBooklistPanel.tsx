import { useEffect, useMemo, useState } from 'react';
import { BookMarked, BookOpenCheck, Plus, Pencil, Printer, Shirt, Trash2, X } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';
import { SchoolLogo } from '@/components/SchoolLogo';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { usePrintSheet } from '@/lib/usePrintSheet';
import {
  addBookEntry,
  deleteBookEntry,
  fetchBooklist,
  updateBookEntry,
  type BookEntry,
} from '@/lib/booklist';
import { SchoolUniformTab } from '@/components/PortalQuickActions';
import { TermSyllabusReadOnly, TermSyllabusTab } from '@/components/TermSyllabusTab';

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

const canManage = (role: string | undefined | null): boolean =>
  role === 'admin' || role === 'office_assistant' || role === 'accountant';

type EditState = { id: string | null; class_name: string; subject_name: string; book_title: string; publisher: string; edition: string };

const emptyEdit: EditState = { id: null, class_name: '', subject_name: '', book_title: '', publisher: '', edition: '' };

export function SchoolBooklistPanel({ onToast, portalClassName }: { onToast: (message: string) => void; portalClassName?: string }) {
  const { profile } = useAuth();
  const { classes } = useClassSections();
  const [tab, setTab] = useState<'books' | 'uniform' | 'syllabus'>('books');
  const [books, setBooks] = useState<BookEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [editing, setEditing] = useState<EditState | null>(null);
  const [filterClass, setFilterClass] = useState('');
  const [busy, setBusy] = useState(false);
  const [printing, setPrinting] = useState(false);

  const load = async () => {
    setLoading(true);
    const { books: list, error: err } = await fetchBooklist();
    setBooks(list);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const manageable = canManage(profile?.role);

  const handleSave = async () => {
    if (!editing) return;
    if (!editing.class_name.trim() || !editing.subject_name.trim() || !editing.book_title.trim()) {
      onToast('Class, subject and book title are required.');
      return;
    }
    setBusy(true);
    if (editing.id) {
      const { error } = await updateBookEntry(editing.id, {
        class_name: editing.class_name.trim(),
        subject_name: editing.subject_name.trim(),
        book_title: editing.book_title.trim(),
        publisher: editing.publisher.trim(),
        edition: editing.edition.trim(),
      });
      setBusy(false);
      if (error) { onToast(error); return; }
      onToast('Book entry updated.');
    } else {
      const { error } = await addBookEntry({
        class_name: editing.class_name.trim(),
        subject_name: editing.subject_name.trim(),
        book_title: editing.book_title.trim(),
        publisher: editing.publisher.trim(),
        edition: editing.edition.trim(),
        created_by: profile?.id ?? null,
      });
      setBusy(false);
      if (error) { onToast(error); return; }
      onToast('Book added to the list.');
    }
    setEditing(null);
    void load();
  };

  const handleDelete = async (id: string) => {
    setBusy(true);
    const { error } = await deleteBookEntry(id);
    setBusy(false);
    if (error) { onToast(error); return; }
    onToast('Book entry removed.');
    void load();
  };

  const filtered = filterClass ? books.filter((b) => b.class_name === filterClass) : books;

  const groupedForPrint = useMemo(() => {
    const map = new Map<string, typeof filtered>();
    for (const book of filtered) {
      const list = map.get(book.class_name) ?? [];
      list.push(book);
      map.set(book.class_name, list);
    }
    return [...map.entries()].sort(([a], [b]) => a.localeCompare(b));
  }, [filtered]);

  const printContent = useMemo(() => {
    if (filtered.length === 0) return null;
    return (
      <section className="print-only print-dmc-sheet print-booklist-sheet" aria-hidden="true">
        <div className="print-header">
          <SchoolLogo alt={`${SCHOOL_NAME} logo`} />
          <div className="print-header-copy">
            <h1>{SCHOOL_NAME}</h1>
            <p>{filterClass ? `Class ${filterClass} Booklist` : 'School Booklist — All Classes'}</p>
          </div>
        </div>
        {groupedForPrint.map(([className, classBooks]) => (
          <div className="print-fee-section" key={className}>
            <h2>Class {className}</h2>
            <table className="print-dmc-table">
              <thead>
                <tr><th>Subject</th><th>Book Title</th><th>Publisher / Company</th><th>Edition</th></tr>
              </thead>
              <tbody>
                {classBooks.map((book) => (
                  <tr key={book.id}>
                    <td>{book.subject_name}</td>
                    <td>{book.book_title}</td>
                    <td>{book.publisher || '—'}</td>
                    <td>{book.edition || '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ))}
        <div className="print-signatures">
          <div className="print-signature"><span>Librarian</span></div>
          <div className="print-signature"><span>Class Teacher</span></div>
          <div className="print-signature"><span>Principal</span></div>
        </div>
      </section>
    );
  }, [filtered, groupedForPrint, filterClass]);

  const printSheet = usePrintSheet(printing, printContent);

  const handlePrint = () => {
    if (filtered.length === 0) return;
    setPrinting(true);
    window.setTimeout(() => { window.print(); setPrinting(false); }, 150);
  };

  if (loading && tab === 'books') return <section className="panel"><p className="empty-state">Loading booklist…</p></section>;

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      {printSheet}
      <div className="panel-header">
        <div>
          <span className="eyebrow">School Syllabus &amp; Dress Code</span>
          <h2>Booklist &amp; Uniform</h2>
          <p className="panel-subtitle">
            {manageable
              ? 'Manage the prescribed books and school uniform for summer and winter.'
              : 'The prescribed books and school uniform for each season.'}
          </p>
        </div>
        <BookMarked size={20} />
      </div>

      <div className="inbox-tabs" style={{ display: 'flex', gap: '4px', padding: '0 20px', borderBottom: '1px solid var(--border)' }}>
        <button
          type="button"
          className={`inbox-tab${tab === 'books' ? ' active' : ''}`}
          onClick={() => setTab('books')}
        >
          <BookMarked size={14} /> Books
        </button>
        <button
          type="button"
          className={`inbox-tab${tab === 'uniform' ? ' active' : ''}`}
          onClick={() => setTab('uniform')}
        >
          <Shirt size={14} /> School Uniform
        </button>
        <button
          type="button"
          className={`inbox-tab${tab === 'syllabus' ? ' active' : ''}`}
          onClick={() => setTab('syllabus')}
        >
          <BookOpenCheck size={14} /> Term-wise Syllabus
        </button>
      </div>

      {tab === 'books' ? (
        <>
          {error && <p className="dmc-warning">{error}</p>}
          <div style={{ padding: '0 20px 20px' }}>
            <div style={{ display: 'flex', gap: '12px', alignItems: 'center', marginBottom: '14px', flexWrap: 'wrap' }}>
              <label className="form-field" style={{ flex: '1 1 180px', margin: 0 }}>
                <span className="form-label">Filter by class</span>
                <select value={filterClass} onChange={(e) => setFilterClass(e.target.value)}>
                  <option value="">All classes / Overall</option>
                  {classes.map((cls) => <option key={cls} value={cls}>{cls}</option>)}
                </select>
              </label>
              <button type="button" className="secondary-button" onClick={handlePrint} disabled={filtered.length === 0}>
                <Printer size={15} /> Print Booklist (A4)
              </button>
              {manageable && !editing && (
                <button type="button" className="primary-button" onClick={() => setEditing({ ...emptyEdit })}>
                  <Plus size={16} /> Add book
                </button>
              )}
            </div>

            {editing && (
              <div style={{ border: '1px solid var(--border-color)', borderRadius: '12px', padding: '16px', marginBottom: '14px' }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
                  <strong>{editing.id ? 'Edit book entry' : 'Add a new book'}</strong>
                  <button type="button" className="icon-button" onClick={() => setEditing(null)}><X size={16} /></button>
                </div>
                <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
                  <label className="form-field" style={{ flex: '1 1 140px' }}>
                    <span className="form-label">Class</span>
                    <select value={editing.class_name} onChange={(e) => setEditing({ ...editing, class_name: e.target.value })}>
                      <option value="">Select class</option>
                      {classes.map((cls) => <option key={cls} value={cls}>{cls}</option>)}
                    </select>
                  </label>
                  <label className="form-field" style={{ flex: '1 1 140px' }}>
                    <span className="form-label">Subject</span>
                    <input type="text" value={editing.subject_name} onChange={(e) => setEditing({ ...editing, subject_name: e.target.value })} placeholder="e.g. Mathematics" maxLength={100} />
                  </label>
                  <label className="form-field" style={{ flex: '1 1 200px' }}>
                    <span className="form-label">Book title</span>
                    <input type="text" value={editing.book_title} onChange={(e) => setEditing({ ...editing, book_title: e.target.value })} placeholder="e.g. New Syllabus Mathematics" maxLength={200} />
                  </label>
                  <label className="form-field" style={{ flex: '1 1 160px' }}>
                    <span className="form-label">Publisher</span>
                    <input type="text" value={editing.publisher} onChange={(e) => setEditing({ ...editing, publisher: e.target.value })} placeholder="e.g. Oxford University Press" maxLength={200} />
                  </label>
                  <label className="form-field" style={{ flex: '1 1 100px' }}>
                    <span className="form-label">Edition</span>
                    <input type="text" value={editing.edition} onChange={(e) => setEditing({ ...editing, edition: e.target.value })} placeholder="e.g. 3rd Edition" maxLength={100} />
                  </label>
                </div>
                <div style={{ marginTop: '12px' }}>
                  <button type="button" className="primary-button" disabled={busy} onClick={() => void handleSave()}>
                    {editing.id ? 'Update' : 'Add'} book
                  </button>
                </div>
              </div>
            )}

            {filtered.length === 0 ? (
              <p className="empty-state">No books have been added yet.{manageable ? ' Click "Add book" to get started.' : ''}</p>
            ) : (
              <div className="table-wrap">
                <table>
                  <thead><tr><th>Class</th><th>Subject</th><th>Book title</th><th>Publisher</th><th>Edition</th>{manageable && <th></th>}</tr></thead>
                  <tbody>
                    {filtered.map((book) => (
                      <tr key={book.id}>
                        <td>{book.class_name}</td>
                        <td>{book.subject_name}</td>
                        <td>{book.book_title}</td>
                        <td className="muted-cell">{book.publisher || '—'}</td>
                        <td className="muted-cell">{book.edition || '—'}</td>
                        {manageable && (
                          <td style={{ display: 'flex', gap: '6px' }}>
                            <button type="button" className="icon-button" title="Edit" onClick={() => setEditing({ id: book.id, class_name: book.class_name, subject_name: book.subject_name, book_title: book.book_title, publisher: book.publisher ?? '', edition: book.edition ?? '' })}>
                              <Pencil size={14} />
                            </button>
                            <button type="button" className="icon-button" title="Delete" disabled={busy} onClick={() => void handleDelete(book.id)}>
                              <Trash2 size={14} />
                            </button>
                          </td>
                        )}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </>
      ) : tab === 'uniform' ? (
        <SchoolUniformTab onToast={onToast} />
      ) : portalClassName ? (
        <TermSyllabusReadOnly className={portalClassName} />
      ) : (
        <TermSyllabusTab onToast={onToast} />
      )}
    </section>
  );
}
