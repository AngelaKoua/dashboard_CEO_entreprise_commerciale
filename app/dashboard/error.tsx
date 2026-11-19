"use client";

export default function DashboardError({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  const fr = typeof document !== "undefined" && document.documentElement.lang === "fr";
  return (
    <div className="mx-auto mt-16 max-w-md rounded-xl border border-line bg-surface p-8 text-center">
      <h1 className="text-lg font-semibold text-ink">{fr ? "Une erreur est survenue." : "Something went wrong."}</h1>
      <p className="mt-2 text-sm break-words text-ink-3">{error.message}</p>
      <button onClick={reset} className="mt-4 rounded-lg bg-brand px-4 py-2 text-sm font-semibold text-white hover:opacity-90">
        {fr ? "Réessayer" : "Try again"}
      </button>
    </div>
  );
}
