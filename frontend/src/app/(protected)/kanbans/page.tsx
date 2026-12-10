import { SignOutButton } from "@/features/auth/components/sign-out-button";

export default function KanbansPage() {
  return (
    <main className="flex flex-col gap-6 p-6">
      <div className="flex items-center justify-between gap-4">
        <h1 className="text-2xl font-semibold">Kanbans</h1>
        <SignOutButton />
      </div>
    </main>
  );
}
