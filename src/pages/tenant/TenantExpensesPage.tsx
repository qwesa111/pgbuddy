import { Link, useSearchParams } from 'react-router-dom';
import { ExpenseTrackerPage } from '../../features/expenses/ExpenseTrackerPage';

export function TenantExpensesPage() {
  const [searchParams] = useSearchParams();
  if (searchParams.get('tab') === 'shared') {
    return (
      <main className="mx-auto max-w-3xl space-y-4 px-4 py-8">
        <section className="rounded-2xl border border-slate-200 bg-white p-6 text-center dark:border-slate-700 dark:bg-slate-900">
          <h1 className="text-xl font-bold">Roommate Splits</h1>
          <p className="mt-2 text-sm text-slate-600 dark:text-slate-300">
            Shared expense records are not connected to the live expense service yet. No sample transactions are shown.
          </p>
          <Link to="/tenant/expenses" className="mt-4 inline-flex min-h-10 items-center rounded-xl bg-emerald-700 px-4 text-sm font-semibold text-white">
            Open Expense Tracker
          </Link>
        </section>
      </main>
    );
  }
  return <ExpenseTrackerPage scope="TENANT_PERSONAL" />;
}
