# Project memory

## Product intent & audience

- School management application (domain "schooldesk") for Ujala Public School
- Core modules: admissions, fees, student records, notices, Wall of Fame, Question Paper Generator & Paper Vault, Staff Meetings, Teacher Diary & Copy Audit, School Booklist & Term-wise Syllabus, Staff Management, Fee Management, Finance, Reports, System Setup, Utility, and built-in "School Assistant" chatbot
- Five user roles: **Admin**, **Teacher**, **Parent**, **Accountant**, **Office Assistant** (no self-registration)
- Admin has exclusive control over account lifecycle (create, suspend, reactivate, remove Teacher & Parent accounts only; cannot remove own account)
- Staff Meetings, Teacher Diary & Audit, and syllabus generator controls hidden from Student/Parent roles
- Multiple themes: Light, Dark, "Espresso/Amber" ("Ujala Espresso"), switchable via header pills

## Brand personality & voice

- Greeting convention: "Assalam-o-Alaikum {firstName}" with first-name personalization; thin, understated microcopy ("Ready to help")

## Visual design & UX direction

- Stack: Vite + React + Supabase + Tailwind CSS + lucide-react icons; `@/` path alias per `.bolt/prompt`
- **Mobile-Only Split Theme (< 768px, non-admin roles only)**: deep midnight navy/indigo header with school icon, centered round profile notch, hamburger drawer; dark translucent search pill; S-curve wave divider into frosted lavender-gray body; 3-column neumorphic tile grid; curved frosted bottom bar. Same skin on inner pages and modals; desktop (>768px) and Admin Portal untouched
- **Mobile welcome block**: round profile photo (initials fallback), role pill, "Welcome, [name]", quick-action button; in-page dashboard welcome heading hidden on phones
- **Workspace sidebar**: `NAV_SECTIONS`/`NavButton` in `src/App.tsx`; 16px semibold ellipsized text, 40px rounded-xl colored gradient icon badges, amber-gold section headers, left accent bar + warm gradient on active. Espresso: gold-amber headers, warm cream text; Dark: off-white text, amber headers
- **Espresso palette**: surfaces `#241F1C`/`#2A231F`; burnt-orange accents `#E87A3E`/`#FB923C`/`#d97736`; borders `#4a3830`; modal theming `#241b17` with cream/beige text `#f5ebe0`/`#cbbba8`. Scoped to Espresso only
- **Examination module**: header has "Print Report Cards" button opening an **Espresso-themed Bulk Print modal** (#241b17/#4a3830/#d97736, cream text) with 3 modes — Whole Class & Section, Single Student (Name/Roll No/Admission ID), Custom Range (e.g. `1–5`, `SD-2415–SD-2420`); live count of recipients; each card prints on its own page (page-break rule). Printable sheet extracted into shared `ExamReportCardSheet` component used by both single and bulk printing
- **Ink-friendly print styles**: shared print block in `src/index.css` — white background, near-black text, pale gray borders, grayscale photos, no shadows/fills; non-print UI (counter, helper notes, remarks-bank badge) hidden via `print:hidden`/`@media print`
- **Report Card modal Close/Print behavior verified**: backdrop click, Close buttons, and × all only dismiss; printing via body portal never navigates — user stays on Examination page with class/section/filters intact
- Report card modals ("Add a subject", "Report Card", "Passing Policy") fully Espresso-darkened
- **School Assistant UI**: draggable launcher, two-line greeting bubble, "Check with AI" buttons in Paper Vault/Marks Entry (Paper Checking Mode); admin/teacher/office_assistant only
- Admission photo flow: crop modal with round guide, zoom slider, square save
- Login: username + password; blue default-password info box; first-admin bootstrap link
- WhatsApp reminder/salary-slip links via `https://wa.me/`
- Wall of Fame: side-by-side Junior/Senior shared cards, edit modal for Admin/Office Assistant/Accountant
- Question Papers: Generator + Saved Papers (inline edit, A4 print, answer key, watermark)
- Content protection: `user-select: none` on sensitive tables, blur + "Protected" badge, print notice page
- Print branding: shared letterhead + `SchoolLogo`, `print-color-adjust: exact`, office + Principal signature footer
- Term-wise Syllabus: index-photo upload, "Read with School Assistant", A4 print; read-only for non-privileged roles
- Some panels use semantic CSS variables (`--text`, `--primary`, `--border`) undefined in base styles — themes must supply dark-friendly values
- Exam & Session History: expandable drawer rows grouped by session, promotion summary banner, themed Light/Dark/Espresso

## Decisions, constraints & rationale

- Mobile redesign scoped by viewport + role; admins excluded; "bridge" approach (mobile shell mounts only <768px); session switcher + bell relocated into mobile header tools
- Welcome block, assistant drag, bulk print modal all presentation-only — no DB changes; 5px drag threshold preserves tap-to-toggle
- Bulk print reuses the single report card print pipeline for identical output; modal-side effects implemented as proper React effects (not render-time)
- Supabase Auth requires email → usernames map to pseudo-emails (`username@schooldesk.local`); account lifecycle via SECURITY DEFINER RPCs
- Default password `schooldesk123` fallback via DB function; known tradeoff, user informed
- Client points solely at user's new Supabase project (no old-project fallback); resilient fetch layer retries reads twice then serves cache; writes never faked
- **DB migration**: 23 ordered batches relayed (104 tables total, fully matching history); batch issues resolved by aligning early constraints with final relaxed rules and name-matched idempotent drop-loops
- **RLS tightening**: three SECURITY DEFINER functions (password setting, meeting approvals, fee recalculation) locked to signed-in roles; dropdowns/notes/notices require staff sign-in. Intentionally public: bootstrap checks, first-admin setup, default-password fallback, certificate verification, parent message-to-Principal writes
- **Pending user action (blocks writes)**: `.env` `VITE_SUPABASE_ANON_KEY` rejected by new project (key from old account) — user must replace it

## Open questions & assumptions

- Awaiting user's updated `VITE_SUPABASE_ANON_KEY` for the new Supabase project before writes work end-to-end
- Assumed custom range parsing covers both plain roll numbers and `SD-` prefixed admission IDs; confirm edge cases (gaps, missing students) behavior