import Link from "next/link";

export default function NotFound() {
  return (
    <main className="flex flex-col items-start gap-2 p-6">
      <h1 className="text-lg font-semibold">This page does not exist.</h1>
      <Link href="/kanbans" className="underline">
        Go to your kanbans
      </Link>
    </main>
  );
}
