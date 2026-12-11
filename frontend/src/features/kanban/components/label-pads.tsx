import { useEffect, useRef, useState, type KeyboardEvent } from "react";

import { PlusIcon } from "@/components/icons";

import { NameForm } from "./name-form";

export type Label<Colour extends string> = { key: string; name: string; colour: Colour };

/**
 * The editor on the ledge: one small pad of paper for each label of a kanban.
 * A pad is picked up to write its name, change its colour or throw it away.
 */
export function LabelPads<Colour extends string>({
  noun,
  listName,
  items,
  colours,
  nextColour,
  limit,
  nameMaxLength,
  lockedKey,
  removeNote,
  colourClass,
  describeError,
  onCreate,
  onUpdate,
  onRemove,
  onDone,
}: {
  /** "type" or "tag": the word in each control. */
  noun: string;
  listName: string;
  items: Label<Colour>[];
  colours: readonly Colour[];
  /** The colour of the next new pad. */
  nextColour: Colour;
  limit: number;
  nameMaxLength: number;
  /** This one cannot be removed. */
  lockedKey?: string;
  /** What removing does to the cards. */
  removeNote: string;
  colourClass: (colour: Colour) => string;
  describeError: (error: unknown) => string;
  onCreate: (name: string, colour: Colour) => Promise<unknown>;
  onUpdate: (key: string, name: string, colour: Colour) => Promise<unknown>;
  onRemove: (key: string) => Promise<unknown>;
  onDone: () => void;
}) {
  const [selectedKey, setSelectedKey] = useState<string | null>(null);
  const [adding, setAdding] = useState(false);
  const [asking, setAsking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  // Shows at once; the server's answer takes over when the pad is put down.
  const [chosen, setChosen] = useState<{ key: string; colour: Colour } | null>(null);
  const addButton = useRef<HTMLButtonElement>(null);
  const added = useRef(false);

  // What the picked-up pad will hold, so a colour saved after a name keeps that name.
  const held = useRef<Label<Colour> | null>(null);
  const queue = useRef<Promise<unknown>>(Promise.resolve());
  // The line on the picked-up pad. Done asks it to save, so a refused name is seen.
  const lineSave = useRef<(() => Promise<boolean>) | null>(null);
  // A press and its click ask the same question, so the answer is used once.
  const finishing = useRef(false);

  async function finish() {
    if (finishing.current) return;
    finishing.current = true;
    const saved = lineSave.current ? await lineSave.current() : true;
    if (saved) onDone();
    else finishing.current = false;
  }

  const shown = items.map((item) =>
    item.key === chosen?.key ? { ...item, colour: chosen.colour } : item,
  );
  const selected = shown.find((item) => item.key === selectedKey) ?? null;
  const Noun = noun.charAt(0).toUpperCase() + noun.slice(1);

  useEffect(() => {
    if (adding || !added.current) return;
    added.current = false;
    addButton.current?.focus();
  }, [adding]);

  function pick(item: Label<Colour> | null) {
    held.current = item;
    setSelectedKey(item?.key ?? null);
    setChosen(null);
    setAsking(false);
    setFailure(null);
  }

  /** Sends changes one after the other, so an older one cannot arrive last. */
  function update(change: Partial<Label<Colour>>): Promise<unknown> {
    const before = held.current;
    if (!before) return Promise.resolve();
    const next = { ...before, ...change };
    held.current = next;
    const request = queue.current.then(() => onUpdate(next.key, next.name, next.colour));
    queue.current = request.catch(() => {
      if (held.current === next) held.current = before;
    });
    return request;
  }

  async function run(action: () => Promise<unknown>) {
    setFailure(null);
    try {
      await action();
    } catch (error) {
      setFailure(describeError(error));
    }
  }

  function handleKeyDown(event: KeyboardEvent) {
    if (event.key === "Escape") pick(null);
  }

  function closeAdding() {
    added.current = true;
    setAdding(false);
  }

  return (
    <div className="pads-editor" onKeyDown={handleKeyDown}>
      <ul aria-label={listName} className="pads">
        {shown.map((item) => (
          <li key={item.key}>
            <button
              type="button"
              className={`label-pad ${colourClass(item.colour)}`}
              aria-pressed={item.key === selectedKey}
              onClick={() => {
                setAdding(false);
                pick(item.key === selectedKey ? null : item);
              }}
            >
              {item.name}
            </button>
          </li>
        ))}
        {items.length < limit ? (
          <li>
            {adding ? (
              <div className={`label-pad label-pad-writing ${colourClass(nextColour)}`}>
                <NameForm
                  label={`New ${noun} name`}
                  submitLabel={`Add ${noun}`}
                  placeholder="Name…"
                  maxLength={nameMaxLength}
                  describeError={describeError}
                  onDismiss={closeAdding}
                  onSave={async (name) => {
                    await onCreate(name, nextColour);
                    closeAdding();
                  }}
                />
              </div>
            ) : (
              <button
                type="button"
                ref={addButton}
                aria-label={`Add ${noun}`}
                className="label-pad add-pad"
                onClick={() => {
                  pick(null);
                  setAdding(true);
                }}
              >
                <PlusIcon />
              </button>
            )}
          </li>
        ) : null}
      </ul>
      <button
        type="button"
        className="link pads-done"
        // The press asks the line to save before the ledge can change height under the pointer.
        onPointerDown={(event) => {
          if (event.button === 0) void finish();
        }}
        onClick={(event) => {
          // A keyboard press has no pointerdown; a pointer press was answered there.
          if (event.detail === 0) void finish();
        }}
      >
        Done
      </button>

      {selected ? (
        <div role="group" aria-label={`${Noun} "${selected.name}"`} className="pad-tray">
          <div className="pad-name">
            <NameForm
              key={selected.key}
              label={`${Noun} name`}
              submitLabel="Save name"
              initialValue={selected.name}
              maxLength={nameMaxLength}
              describeError={describeError}
              stayOpen
              saveRef={lineSave}
              onDismiss={() => pick(null)}
              onSave={async (name) => {
                await update({ name });
              }}
            />
          </div>
          <fieldset className="flex flex-wrap">
            <legend className="sr-only">Colour</legend>
            {colours.map((colour) => (
              <label key={colour} className={`colour-dot ${colourClass(colour)}`}>
                <input
                  type="radio"
                  name={`${noun}-colour`}
                  className="sr-only"
                  checked={selected.colour === colour}
                  onChange={() => {
                    setChosen({ key: selected.key, colour });
                    void run(async () => {
                      try {
                        await update({ colour });
                      } catch (error) {
                        setChosen(null);
                        throw error;
                      }
                    });
                  }}
                />
                <span aria-hidden="true" />
                <span className="sr-only">{colour.charAt(0).toUpperCase() + colour.slice(1)}</span>
              </label>
            ))}
          </fieldset>
          {selected.key === lockedKey ? null : asking ? (
            <div className="flex flex-wrap items-center gap-x-3">
              <span className="text-sm font-bold">{removeNote}</span>
              <button
                type="button"
                className="link text-sm text-danger"
                onClick={() => {
                  const key = selected.key;
                  void run(async () => {
                    await onRemove(key);
                    pick(null);
                  });
                }}
              >
                Remove it
              </button>
              <button
                type="button"
                autoFocus
                className="link text-sm"
                onClick={() => setAsking(false)}
              >
                Keep it
              </button>
            </div>
          ) : (
            <button type="button" className="link text-sm" onClick={() => setAsking(true)}>
              Remove {noun}
            </button>
          )}
        </div>
      ) : null}
      {failure ? (
        <p role="alert" className="alert-strip w-full">
          {failure}
        </p>
      ) : null}
    </div>
  );
}
