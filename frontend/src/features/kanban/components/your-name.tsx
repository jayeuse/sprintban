"use client";

import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useState } from "react";

import { updateMyName } from "../api";
import { myProfileQuery, peopleKeys } from "../queries";
import { NameForm } from "./name-form";

/** The name behind your initials. It is written once, on the wall. */
export function YourName() {
  const queryClient = useQueryClient();
  const query = useQuery(myProfileQuery);
  const [writing, setWriting] = useState(false);
  const save = useMutation({
    mutationFn: (name: string) => updateMyName(name),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: peopleKeys.all }),
  });

  const me = query.data;
  if (!me) return null;

  if (writing) {
    return (
      <NameForm
        label="Your name"
        submitLabel="Save my name"
        initialValue={me.name}
        placeholder="First and last name"
        maxLength={60}
        className="max-w-xs"
        onDismiss={() => setWriting(false)}
        onSave={async (name) => {
          await save.mutateAsync(name);
          setWriting(false);
        }}
      />
    );
  }
  return (
    <button type="button" className="link text-sm" onClick={() => setWriting(true)}>
      {me.name ? `Your name: ${me.name}` : "Write your name"}
    </button>
  );
}
