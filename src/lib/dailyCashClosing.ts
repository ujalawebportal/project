import { supabase } from '@/lib/supabase';

// The Roznamcha (daily cash closing) report pulls every fee payment, other income and
// expense for a single date, then splits the fee collection by Cash vs Bank/Online so
// the counter knows exactly what cash is in the drawer at closing.

export type CashClosingBreakdown = {
  // Fee payments collected on this date, split by method
  feeCash: number;
  feeBank: number;
  feeOnline: number;
  feeTotal: number;
  feeCount: number;
  // Other income collected on this date, split by method
  incomeCash: number;
  incomeBank: number;
  incomeOnline: number;
  incomeTotal: number;
  incomeCount: number;
  // Expenses paid on this date, split by method
  expenseCash: number;
  expenseBank: number;
  expenseOnline: number;
  expenseTotal: number;
  expenseCount: number;
  // Net cash in hand at counter closing
  totalCashIn: number;
  totalCashOut: number;
  netCashInHand: number;
};

export type CashClosingDetailRow = {
  kind: 'fee' | 'income' | 'expense';
  description: string;
  payment_mode: string;
  amount: number;
  reference: string | null;
};

export type CashClosingReport = {
  date: string;
  breakdown: CashClosingBreakdown;
  details: CashClosingDetailRow[];
};

const numeric = (value: unknown) => {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
};

const isCash = (mode: string | null) => mode === 'cash';
const isBank = (mode: string | null) => mode === 'bank' || mode === 'cheque';
const isOnline = (mode: string | null) => mode === 'online';

export async function fetchDailyCashClosing(date: string): Promise<{ report: CashClosingReport | null; error: string | null }> {
  try {
    const next = new Date(`${date}T00:00:00`);
    next.setDate(next.getDate() + 1);
    const dateEnd = next.toISOString().slice(0, 10);

    const [feeResult, incomeResult, expenseResult] = await Promise.all([
      supabase.from('school_fee_payments').select('amount, method, payment_date, voided, receipt_number, student_id').eq('payment_date', date).eq('voided', false),
      supabase.from('school_other_income').select('amount, payment_mode, income_date, reference, notes').eq('income_date', date),
      supabase.from('school_expenses').select('amount, payment_mode, expense_date, reference, description, paid_to').eq('expense_date', date),
    ]);

    if (feeResult.error) return { report: null, error: feeResult.error.message };
    if (incomeResult.error) return { report: null, error: incomeResult.error.message };
    if (expenseResult.error) return { report: null, error: expenseResult.error.message };

    const fees = (feeResult.data ?? []) as unknown as Array<{ amount: unknown; method: string | null; voided: boolean; receipt_number: string | null; student_id: string }>;
    const incomes = (incomeResult.data ?? []) as unknown as Array<{ amount: unknown; payment_mode: string | null; reference: string | null; notes: string | null }>;
    const expenses = (expenseResult.data ?? []) as unknown as Array<{ amount: unknown; payment_mode: string | null; reference: string | null; description: string | null; paid_to: string | null }>;

    const breakdown: CashClosingBreakdown = {
      feeCash: 0, feeBank: 0, feeOnline: 0, feeTotal: 0, feeCount: 0,
      incomeCash: 0, incomeBank: 0, incomeOnline: 0, incomeTotal: 0, incomeCount: 0,
      expenseCash: 0, expenseBank: 0, expenseOnline: 0, expenseTotal: 0, expenseCount: 0,
      totalCashIn: 0, totalCashOut: 0, netCashInHand: 0,
    };

    const details: CashClosingDetailRow[] = [];

    for (const fee of fees) {
      const amt = numeric(fee.amount);
      breakdown.feeTotal += amt;
      breakdown.feeCount++;
      if (isCash(fee.method)) breakdown.feeCash += amt;
      else if (isBank(fee.method)) breakdown.feeBank += amt;
      else if (isOnline(fee.method)) breakdown.feeOnline += amt;
      else breakdown.feeBank += amt;
      details.push({ kind: 'fee', description: `Fee receipt ${fee.receipt_number ?? '—'}`, payment_mode: fee.method ?? 'cash', amount: amt, reference: fee.receipt_number });
    }

    for (const inc of incomes) {
      const amt = numeric(inc.amount);
      breakdown.incomeTotal += amt;
      breakdown.incomeCount++;
      if (isCash(inc.payment_mode)) breakdown.incomeCash += amt;
      else if (isBank(inc.payment_mode)) breakdown.incomeBank += amt;
      else if (isOnline(inc.payment_mode)) breakdown.incomeOnline += amt;
      else breakdown.incomeBank += amt;
      details.push({ kind: 'income', description: inc.notes || inc.reference || 'Other income', payment_mode: inc.payment_mode ?? 'cash', amount: amt, reference: inc.reference });
    }

    for (const exp of expenses) {
      const amt = numeric(exp.amount);
      breakdown.expenseTotal += amt;
      breakdown.expenseCount++;
      if (isCash(exp.payment_mode)) breakdown.expenseCash += amt;
      else if (isBank(exp.payment_mode)) breakdown.expenseBank += amt;
      else if (isOnline(exp.payment_mode)) breakdown.expenseOnline += amt;
      else breakdown.expenseBank += amt;
      details.push({ kind: 'expense', description: exp.description || exp.paid_to || 'Expense', payment_mode: exp.payment_mode ?? 'cash', amount: amt, reference: exp.reference });
    }

    breakdown.totalCashIn = breakdown.feeCash + breakdown.incomeCash;
    breakdown.totalCashOut = breakdown.expenseCash;
    breakdown.netCashInHand = breakdown.totalCashIn - breakdown.totalCashOut;

    // Sort details by kind for readable output
    const order = { fee: 0, income: 1, expense: 2 };
    details.sort((a, b) => order[a.kind] - order[b.kind]);

    return { report: { date, breakdown, details }, error: null };
  } catch (err) {
    return { report: null, error: String(err) };
  }
}
