import { useEffect, useMemo, useState } from 'react';
import { CreditCard, Loader as Loader2, Printer, Search, X } from 'lucide-react';
import { QRCodeSVG } from 'qrcode.react';
import { SchoolLogo } from '@/components/SchoolLogo';
import { PersonAvatar } from '@/components/PersonAvatar';
import { staffQrValue } from '@/lib/qrPayload';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { fetchInstitutionProfile, type InstitutionProfile } from '@/lib/systemSetup';
import { staffId } from '@/lib/staffDirectory';
import type { StaffMemberRecord } from '@/lib/staffProfile';

const ROLE_LABELS: Record<string, string> = {
  admin: 'Administrator',
  teacher: 'Teacher',
  office_assistant: 'Office Assistant',
  accountant: 'Accountant',
  support_staff: 'Support Staff',
};

const dash = (value: string | null | undefined): string => (value ?? '').trim() || '—';

function StaffCardFace({ member, side, institution }: { member: StaffMemberRecord; side: 'front' | 'back'; institution: InstitutionProfile | null }) {
  const schoolName = institution?.school_name || SCHOOL_NAME;
  const roleLabel = ROLE_LABELS[member.role] ?? member.role;

  if (side === 'back') {
    return (
      <div className="sic-card sic-back staff-id-back">
        <div className="sic-band sic-band-back">
          <span className="sic-band-copy">
            <strong>{schoolName}</strong>
            <small>Staff ID Card</small>
          </span>
          <span className="sic-role">Back</span>
        </div>
        <div className="sic-back-body">
          <div className="sic-back-rows">
            <p><b>Designation</b>{roleLabel}</p>
            <p><b>Phone</b>{dash(member.mobile_number)}</p>
            <p><b>CNIC</b>{dash(member.cnic)}</p>
            <p><b>Address</b>{dash(member.home_address)}</p>
          </div>
          <div className="sic-back-qr">
            <QRCodeSVG
              value={staffQrValue(member.id)}
              size={72}
              level="M"
              marginSize={0}
              bgColor="#ffffff"
              fgColor="#0f172a"
              title={`Attendance code for ${member.full_name}`}
            />
            <span>Scan for check-in</span>
          </div>
        </div>
        <div className="sic-back-foot">
          <span className="sic-return">If found, please return to {schoolName}.</span>
        </div>
      </div>
    );
  }

  return (
    <div className="sic-card sic-front staff-id-front">
      <div className="sic-band">
        <span className="sic-logo-badge"><SchoolLogo alt={`${schoolName} logo`} className="sic-logo" /></span>
        <span className="sic-band-copy">
          <strong>{schoolName}</strong>
          <small>Staff Identity Card</small>
        </span>
        <span className="sic-role">Staff</span>
      </div>
      <div className="sic-main">
        <div className="sic-photo-wrap">
          <PersonAvatar photoUrl={member.photo_url} name={member.full_name} className="sic-photo" />
        </div>
        <div className="sic-fields">
          <strong className="sic-name">{member.full_name}</strong>
          <span className="sic-class">{roleLabel}</span>
          <div className="sic-codes">
            <span className="sic-chip">ID <b>{member.staff_code ?? staffId(member.id)}</b></span>
          </div>
        </div>
      </div>
      <div className="sic-strip">
        <span className="sic-valid">Staff ID <b>{member.staff_code ?? staffId(member.id)}</b></span>
      </div>
    </div>
  );
}

function StaffCardPair({ member, institution }: { member: StaffMemberRecord; institution: InstitutionProfile | null }) {
  return (
    <div className="sic-pair sic-staff sic-landscape">
      <StaffCardFace member={member} side="front" institution={institution} />
      <StaffCardFace member={member} side="back" institution={institution} />
    </div>
  );
}

export function StaffIdCardGenerator({ staff, onClose, onToast }: {
  staff: StaffMemberRecord[];
  onClose: () => void;
  onToast: (message: string) => void;
}) {
  const [search, setSearch] = useState('');
  const [printing, setPrinting] = useState(false);
  const [institution, setInstitution] = useState<InstitutionProfile | null>(null);

  useEffect(() => {
    void fetchInstitutionProfile().then(({ profile }) => setInstitution(profile));
  }, []);

  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    if (!term) return staff.filter((m) => m.status === 'active');
    return staff.filter((m) =>
      m.full_name.toLowerCase().includes(term)
      || (m.staff_code ?? staffId(m.id)).toLowerCase().includes(term)
      || (m.mobile_number ?? '').includes(term)
      || (m.role).includes(term),
    );
  }, [staff, search]);

  const printSheet = usePrintSheet(printing, printing ? (
    <section className="print-only print-id-sheet" aria-hidden="true">
      <style>{'@page { size: A4 portrait; margin: 8mm; }'}</style>
      {filtered.map((member) => (
        <div key={member.id} className="print-id-pair-wrap">
          <StaffCardPair member={member} institution={institution} />
        </div>
      ))}
    </section>
  ) : null);

  const doPrint = () => {
    if (filtered.length === 0) { onToast('No staff members to print.'); return; }
    setPrinting(true);
    window.setTimeout(() => {
      window.print();
      window.setTimeout(() => setPrinting(false), 300);
    }, 60);
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <div className="notice-modal staff-id-modal" onClick={(event) => event.stopPropagation()}>
        <div className="qr-scanner-head">
          <div>
            <span className="eyebrow"><CreditCard size={14} /> Staff ID Cards</span>
            <h2>Print staff ID cards with QR codes</h2>
            <p>Each card carries a unique QR code. Scan it at the gate to check staff in and out.</p>
          </div>
          <button className="icon-button" onClick={onClose} aria-label="Close"><X size={20} /></button>
        </div>

        <div className="staff-id-toolbar">
          <div className="search-field">
            <Search size={18} />
            <input
              value={search}
              onChange={(event) => setSearch(event.target.value)}
              placeholder="Search by name, ID, phone or role"
            />
          </div>
          <span className="result-count">{filtered.length} staff</span>
          <button type="button" className="primary-button" onClick={doPrint} disabled={filtered.length === 0}>
            <Printer size={15} /> Print {filtered.length} card{filtered.length === 1 ? '' : 's'}
          </button>
        </div>

        <div className="staff-id-preview">
          {!institution && <div className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading school details…</div>}
          {filtered.slice(0, 2).map((member) => (
            <StaffCardPair key={member.id} member={member} institution={institution} />
          ))}
          {filtered.length === 0 && <div className="empty-state large">No staff members match your search.</div>}
        </div>

        {filtered.length > 2 && (
          <p className="staff-id-note">
            {filtered.length} cards will be printed. The preview shows the first two — press Print to generate the full set.
          </p>
        )}
      </div>
      {printSheet}
    </div>
  );
}
