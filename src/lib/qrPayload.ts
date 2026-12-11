// The text carried by every QR code the school prints. It is deliberately opaque: a
// lost card reveals an internal reference number and nothing else — no name, no class
// and no fee figure. The format matches the qr_student_payload / qr_gate_pass_payload
// functions in the database, so the printed card and the scanner can never drift apart.

export const QR_PREFIX = 'SD1';

export type StudentQr = { kind: 'student'; id: string };
export type GatePassQr = { kind: 'gate_pass'; id: string };
export type StaffQr = { kind: 'staff'; id: string };
export type QrPayload = StudentQr | GatePassQr | StaffQr;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function studentQrValue(studentId: string): string {
  return `${QR_PREFIX}|S|${studentId}`;
}

export function gatePassQrValue(leaveId: string): string {
  return `${QR_PREFIX}|G|${leaveId}`;
}

export function staffQrValue(userId: string): string {
  return `${QR_PREFIX}|ST|${userId}`;
}

// Reads a scanned code. A full payload is preferred, but a bare identifier is accepted
// too, because some scanners strip the punctuation out of the text they return.
export function parseQrValue(raw: string | null | undefined): QrPayload | null {
  const text = (raw ?? '').trim();
  if (!text) return null;

  const parts = text.split('|');
  if (parts.length === 3 && parts[0] === QR_PREFIX) {
    const id = parts[2];
    if (!UUID.test(id)) return null;
    if (parts[1] === 'S') return { kind: 'student', id };
    if (parts[1] === 'G') return { kind: 'gate_pass', id };
    if (parts[1] === 'ST') return { kind: 'staff', id };
    return null;
  }

  if (UUID.test(text)) return { kind: 'student', id: text };
  return null;
}
