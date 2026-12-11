import { Cake, GraduationCap, Phone, User, UserSquare2 } from 'lucide-react';
import { PersonAvatar } from '@/components/PersonAvatar';
import type { PortalStudent } from '@/lib/portalData';

// The student's own profile as the portal shows it: who they are, which class they are in
// and how the school reaches the family. The school's office records — the admission
// number, the date of birth, the B-Form and CNIC numbers and the list of documents handed
// in at admission — are deliberately not part of this screen, and are not even sent to the
// browser by the database function behind it.
export function PortalProfilePanel({ student }: { student: PortalStudent }) {
  const facts: { label: string; value: string; icon: typeof User }[] = [
    { label: 'Class', value: student.class_name || '—', icon: GraduationCap },
    { label: 'Section', value: student.section_name || '—', icon: UserSquare2 },
    { label: 'Roll no.', value: student.roll_number?.trim() || 'Not assigned yet', icon: Cake },
    { label: 'Contact', value: student.guardian_phone?.trim() || 'Not on record', icon: Phone },
  ];

  return (
    <section className="panel portal-profile-panel">
      <div className="panel-header">
        <div>
          <span className="eyebrow">Student profile</span>
          <h2>{student.full_name}</h2>
          <p className="panel-subtitle">
            These are the details the school holds for you. Ask the school office if anything needs correcting.
          </p>
        </div>
        <User size={20} />
      </div>

      <div className="portal-profile-head">
        <PersonAvatar photoUrl={student.photo_url} name={student.full_name} />
        <div>
          <strong>{student.full_name}</strong>
          <span>
            Father: {student.fathers_name?.trim() || '—'}
          </span>
          <span>{student.class_name} · Section {student.section_name}</span>
        </div>
      </div>

      <div className="portal-profile-grid">
        {facts.map((fact) => {
          const Icon = fact.icon;
          return (
            <div className="portal-profile-fact" key={fact.label}>
              <Icon size={16} />
              <div>
                <span>{fact.label}</span>
                <strong>{fact.value}</strong>
              </div>
            </div>
          );
        })}
      </div>

      <p className="portal-privacy-note">
        For your family's safety this portal does not show the admission number, the date of birth, B-Form or CNIC
        numbers, or the documents handed in at admission. The school office can provide those if they are needed.
      </p>
    </section>
  );
}
