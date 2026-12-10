"use client";

import { useQuery } from "@tanstack/react-query";
import {
  useEffect,
  useId,
  useRef,
  useState,
  type ReactNode,
  type RefObject,
  type KeyboardEvent as ReactKeyboardEvent,
} from "react";
import { z } from "zod";

import { ConfirmButton } from "@/components/confirm-button";
import { LocalTime } from "@/components/local-time";
import { ListSkeleton } from "@/components/skeleton";

import { KanbanApiError } from "../api";
import { TAGS_PER_CARD, tagsOf, type CardTag } from "../card-tags";
import { DEFAULT_TYPES, findType, type CardTypeInfo, type Paper } from "../card-types";
import { describeCardEvent } from "../events";
import { isSameCardPlacement } from "../move-logic";
import { useKanbanMovesContext } from "../move-controller";
import { daysSince } from "../note-facts";
import { namesOf, type Person } from "../people";
import {
  cardHistoryQuery,
  kanbanDetailQuery,
  useDeleteCard,
  usePins,
  useSetCardTag,
  useUpdateCard,
} from "../queries";
import { descriptionSchema, nameSchema, type Board, type Card, type KanbanDetail } from "../schema";
import { Pins, Tally, TagTabs } from "./note";

/** Answers whether the note may close. It saves what was written first. */
type CloseGuard = () => true | Promise<boolean>;

function findCard(kanban: KanbanDetail | null, cardId: string): Card | null {
  if (!kanban) return null;
  for (const board of kanban.boards) {
    const card = board.cards.find((item) => item.id === cardId);
    if (card) return card;
  }
  return null;
}

/** The open card: a large sticky note. Write on the front, turn it over for the rest. */
export function CardDrawer({
  kanbanId,
  cardId,
  onClose,
}: {
  kanbanId: string;
  cardId: string;
  onClose: () => void;
}) {
  const dialogRef = useRef<HTMLDialogElement>(null);
  const closeGuard = useRef<CloseGuard | null>(null);
  const moves = useKanbanMovesContext();
  const boardQuery = useQuery(kanbanDetailQuery(kanbanId));
  const validCardId = z.uuid().safeParse(cardId).success;
  const card = validCardId ? findCard(boardQuery.data ?? null, cardId) : null;
  const pinsFor = usePins(
    (boardQuery.data?.boards ?? []).flatMap((board) =>
      board.cards.flatMap((item) => item.worker_ids),
    ),
  );

  useEffect(() => {
    const dialog = dialogRef.current;
    if (dialog && !dialog.open) dialog.showModal();
  }, []);

  async function loadSavedCard(): Promise<Card | null> {
    const result = await boardQuery.refetch();
    return result.data ? findCard(result.data, cardId) : null;
  }

  function close() {
    dialogRef.current?.close();
  }

  function requestClose() {
    const answer = card && closeGuard.current ? closeGuard.current() : true;
    if (answer === true) close();
    else void answer.then((mayClose) => mayClose && close());
  }

  const closeButton = (
    <button type="button" aria-label="Close card" className="link" onClick={requestClose}>
      Close
    </button>
  );

  let content: ReactNode;
  if (card) {
    content = (
      <CardNote
        key={card.id}
        card={card}
        boards={boardQuery.data?.boards ?? []}
        types={boardQuery.data?.card_types ?? DEFAULT_TYPES}
        tags={boardQuery.data?.card_tags ?? []}
        people={pinsFor(card.worker_ids)}
        guardRef={closeGuard}
        closeButton={closeButton}
        alerts={
          <>
            {/* A failed refresh keeps the note, so what was written is not lost. */}
            {boardQuery.isError ? (
              <p role="alert" className="alert-strip">
                Could not refresh this card.
              </p>
            ) : null}
            {/* The board is inert behind this modal, so a move problem shows here. */}
            {moves?.notice ? (
              <p role="alert" className="alert-strip">
                {moves.notice}
              </p>
            ) : null}
          </>
        }
        onClose={close}
        onGone={onClose}
        onLoadSaved={loadSavedCard}
      />
    );
  } else {
    let message: ReactNode = <CardNotFound />;
    if (validCardId && boardQuery.isPending) {
      message = <ListSkeleton rows={3} />;
    } else if (validCardId && boardQuery.isError && boardQuery.data === undefined) {
      message = (
        <div className="flex flex-col items-start gap-2">
          <p role="alert" className="alert-strip">
            Could not load this card.
          </p>
          <button type="button" className="btn" onClick={() => void boardQuery.refetch()}>
            Retry
          </button>
        </div>
      );
    }
    content = (
      <BigNote paper="yellow">
        <div className="flex justify-end">{closeButton}</div>
        {moves?.notice ? (
          <p role="alert" className="alert-strip">
            {moves.notice}
          </p>
        ) : null}
        {message}
      </BigNote>
    );
  }

  return (
    <dialog
      ref={dialogRef}
      aria-label="Card"
      onClose={onClose}
      onCancel={(event) => {
        // Escape saves first, as Close does.
        event.preventDefault();
        requestClose();
      }}
      className="m-auto w-[min(30rem,calc(100vw-1.25rem))] max-w-none overflow-visible bg-transparent p-0 text-left text-ink backdrop:bg-[rgb(29_35_42/0.55)]"
    >
      {content}
    </dialog>
  );
}

function BigNote({
  paper,
  tags = [],
  people = [],
  children,
}: {
  paper: Paper;
  tags?: CardTag[];
  people?: Person[];
  children: ReactNode;
}) {
  return (
    <div className={`big-note turn paper paper-${paper}`}>
      <TagTabs tags={tags} />
      <Pins people={people} />
      {children}
    </div>
  );
}

function CardNotFound() {
  return (
    <div className="flex flex-col gap-2">
      <h3 className="font-marker text-lg font-bold">Card not found.</h3>
      <p className="text-sm text-muted">This card does not exist or was deleted.</p>
    </div>
  );
}

type Draft = {
  name: string;
  description: string;
  type: string;
  /** The server state that the writing started from. Its version goes with the save. */
  base: Card;
  /** Someone else changed the card. Nothing saves until the user chooses. */
  conflict: boolean;
};

function draftOf(card: Card): Draft {
  return {
    name: card.card_name,
    description: card.description,
    type: card.card_type,
    base: card,
    conflict: false,
  };
}

function isDirty({ name, description, type, base }: Draft): boolean {
  return name !== base.card_name || description !== base.description || type !== base.card_type;
}

function CardNote({
  card,
  boards,
  types,
  tags,
  people,
  guardRef,
  closeButton,
  alerts,
  onClose,
  onGone,
  onLoadSaved,
}: {
  card: Card;
  boards: Board[];
  types: CardTypeInfo[];
  tags: CardTag[];
  people: Person[];
  guardRef: RefObject<CloseGuard | null>;
  closeButton: ReactNode;
  alerts: ReactNode;
  onClose: () => void;
  onGone: () => void;
  onLoadSaved: () => Promise<Card | null>;
}) {
  const id = useId();
  const nameErrorId = `${id}-name-error`;
  const descriptionErrorId = `${id}-description-error`;
  const historyId = `${id}-history`;

  const history = useQuery(cardHistoryQuery(card.id));
  const updateCard = useUpdateCard();
  const deleteCard = useDeleteCard();
  const setCardTag = useSetCardTag();
  // Tags show at once, ahead of the server's answer.
  const [wanted, setWanted] = useState<Record<string, boolean>>({});

  const [draft, setDraft] = useState(() => draftOf(card));
  const [side, setSide] = useState<"front" | "back">("front");
  const [nameError, setNameError] = useState<string | null>(null);
  const [descriptionError, setDescriptionError] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);
  const [keptOpen, setKeptOpen] = useState(false);
  const [loadingSaved, setLoadingSaved] = useState(false);

  // The saves read this, so a save that waits for another one sees the newest text.
  const latest = useRef(draft);
  const inFlight = useRef<Promise<boolean> | null>(null);
  /** Set when the card is deleted or the writing is thrown away. */
  const discarded = useRef(false);
  const turnButton = useRef<HTMLButtonElement>(null);
  const turned = useRef(false);

  // Follow a newer server version only while nothing is written. Else the save must conflict.
  if (card.version > draft.base.version && !isDirty(draft)) setDraft(draftOf(card));

  function edit(change: (current: Draft) => Draft) {
    latest.current = change(latest.current);
    setDraft(latest.current);
  }

  function check({ name, description }: Draft) {
    const parsedName = nameSchema.safeParse(name);
    const parsedDescription = descriptionSchema.safeParse(description);
    setNameError(
      parsedName.success ? null : (parsedName.error.issues[0]?.message ?? "Enter a name."),
    );
    setDescriptionError(
      parsedDescription.success
        ? null
        : (parsedDescription.error.issues[0]?.message ?? "Use 10000 characters or fewer."),
    );
    return parsedName.success && parsedDescription.success
      ? { name: parsedName.data, description: parsedDescription.data }
      : null;
  }

  async function send(sent: Draft, name: string, description: string): Promise<boolean> {
    setFailure(null);
    setSaved(false);
    try {
      const version = await updateCard.mutateAsync({
        id: card.id,
        version: sent.base.version,
        name,
        description,
        // The database keeps the type when none is sent.
        cardType: sent.type === sent.base.card_type ? undefined : sent.type,
      });
      edit((current) => ({
        ...current,
        conflict: false,
        // Text written while the save ran stays.
        name: current.name === sent.name ? name : current.name,
        description: current.description === sent.description ? description : current.description,
        base: { ...current.base, card_name: name, description, card_type: sent.type, version },
      }));
      setSaved(true);
      setKeptOpen(false);
      return true;
    } catch (error) {
      if (error instanceof KanbanApiError && error.code === "SB003") {
        edit((current) => ({ ...current, conflict: true }));
        setFailure("This card changed elsewhere, so your edit was not saved.");
        const refreshed = await onLoadSaved();
        if (refreshed) edit((current) => ({ ...current, base: refreshed }));
      } else if (error instanceof KanbanApiError && error.code === "SB001") {
        discarded.current = true;
        setFailure("This card is no longer there.");
      } else {
        setFailure("Could not save the card. Try again.");
      }
      return false;
    }
  }

  /** `overwrite` is the user's choice to keep their text after a conflict. */
  function save(overwrite = false): true | Promise<boolean> {
    if (inFlight.current) {
      return inFlight.current.then((ok) => (ok ? save(overwrite) : false));
    }
    const current = latest.current;
    if (discarded.current || !isDirty(current)) return true;
    if (current.conflict && !overwrite) return Promise.resolve(false);
    const parsed = check(current);
    if (!parsed) return Promise.resolve(false);

    const request = send(current, parsed.name, parsed.description).finally(() => {
      inFlight.current = null;
    });
    inFlight.current = request;
    return request;
  }

  const saveLatest = useRef(save);
  useEffect(() => {
    latest.current = draft;
    saveLatest.current = save;
    guardRef.current = () => {
      const answer = save();
      if (answer === true) return true;
      return answer.then((ok) => {
        setKeptOpen(!ok);
        return ok;
      });
    };
  });

  // Leaving by the browser's Back button removes the note without a close.
  useEffect(() => () => void saveLatest.current(), []);

  useEffect(() => {
    function warn(event: BeforeUnloadEvent) {
      if (!discarded.current && isDirty(latest.current)) event.preventDefault();
    }
    window.addEventListener("beforeunload", warn);
    return () => window.removeEventListener("beforeunload", warn);
  }, []);

  useEffect(() => {
    if (turned.current) turnButton.current?.focus();
  }, [side]);

  function turn(next: "front" | "back") {
    // A name or description that cannot be saved stays in view.
    if (next === "back" && !check(latest.current)) return;
    turned.current = true;
    setSide(next);
    void save();
  }

  const isOn = (tagId: string) => wanted[tagId] ?? card.tag_ids.includes(tagId);
  const cardTags = tagsOf(tags, tags.map((tag) => tag.key).filter(isOn));

  async function toggleTag(tagId: string, on: boolean) {
    setFailure(null);
    setWanted((current) => ({ ...current, [tagId]: on }));
    try {
      await setCardTag.mutateAsync({ cardId: card.id, tagId, on });
    } catch (error) {
      const code = error instanceof KanbanApiError ? error.code : null;
      setFailure(
        code === "SB007"
          ? `A card has at most ${TAGS_PER_CARD} tags.`
          : code === "SB001"
            ? "That tag or card is no longer there."
            : "Could not change the tags. Try again.",
      );
    } finally {
      setWanted((current) =>
        Object.fromEntries(Object.entries(current).filter(([key]) => key !== tagId)),
      );
    }
  }

  async function handleDelete() {
    setFailure(null);
    try {
      await deleteCard.mutateAsync(card.id);
      discarded.current = true;
      onGone();
    } catch (error) {
      if (error instanceof KanbanApiError && error.code === "SB001") {
        setFailure("This card is no longer there.");
      } else {
        setFailure("Could not delete the card. Try again.");
      }
    }
  }

  async function handleLoadSaved() {
    setLoadingSaved(true);
    try {
      const refreshed = await onLoadSaved();
      if (!refreshed) {
        setFailure("This card is no longer there.");
        return;
      }
      edit(() => draftOf(refreshed));
      setNameError(null);
      setDescriptionError(null);
      setFailure(null);
      setSaved(false);
      setKeptOpen(false);
      await history.refetch();
    } finally {
      setLoadingSaved(false);
    }
  }

  function handleNameKeyDown(event: ReactKeyboardEvent<HTMLTextAreaElement>) {
    if (event.key !== "Enter" || event.nativeEvent.isComposing) return;
    event.preventDefault();
    event.currentTarget.form?.querySelector<HTMLTextAreaElement>("[name=description]")?.focus();
  }

  const days = daysSince(draft.base.entered_at);
  const boardName = boards.find((board) => board.id === card.board_id)?.board_name;
  const dirty = isDirty(draft);
  const type = findType(types, draft.type);

  const notices = (
    <>
      {alerts}
      {failure ? (
        <p role="alert" className="alert-strip">
          {failure}
        </p>
      ) : null}
      {draft.conflict ? (
        <div className="flex flex-wrap gap-2">
          <button
            type="button"
            className="btn"
            disabled={loadingSaved}
            onClick={() => void save(true)}
          >
            Keep my text
          </button>
          <button
            type="button"
            className="btn"
            disabled={loadingSaved}
            onClick={() => void handleLoadSaved()}
          >
            Load saved version
          </button>
        </div>
      ) : null}
      {keptOpen ? (
        <button
          type="button"
          className="link self-start"
          onClick={() => {
            discarded.current = true;
            onClose();
          }}
        >
          Close without saving
        </button>
      ) : null}
    </>
  );

  if (side === "front") {
    return (
      <BigNote key="front" paper={type.paper} tags={cardTags} people={people}>
        <div className="flex justify-end">{closeButton}</div>
        {notices}
        <form
          className="-mx-2 flex min-h-0 flex-1 flex-col gap-2"
          onSubmit={(event) => event.preventDefault()}
          onBlur={(event) => {
            // Moving between the name and the description is still writing.
            if (!event.currentTarget.contains(event.relatedTarget)) void save();
          }}
        >
          <div
            className="grow-field font-marker text-2xl leading-tight font-bold"
            data-value={draft.name}
          >
            <textarea
              name="card_name"
              aria-label="Card name"
              rows={1}
              value={draft.name}
              onKeyDown={handleNameKeyDown}
              onChange={(event) => {
                const name = event.target.value.replace(/[\r\n]+/g, " ");
                edit((current) => ({ ...current, name }));
                setNameError(null);
                setSaved(false);
              }}
              aria-invalid={nameError ? true : undefined}
              aria-describedby={nameError ? nameErrorId : undefined}
              className="writing-field"
            />
          </div>
          {nameError ? (
            <p id={nameErrorId} role="alert" className="alert-strip">
              {nameError}
            </p>
          ) : null}
          <textarea
            name="description"
            aria-label="Description"
            placeholder="Write the details here…"
            value={draft.description}
            onChange={(event) => {
              const description = event.target.value;
              edit((current) => ({ ...current, description }));
              setDescriptionError(null);
              setSaved(false);
            }}
            aria-invalid={descriptionError ? true : undefined}
            aria-describedby={descriptionError ? descriptionErrorId : undefined}
            className="writing-field font-marker min-h-24 flex-1 text-lg leading-relaxed"
          />
          {descriptionError ? (
            <p id={descriptionErrorId} role="alert" className="alert-strip">
              {descriptionError}
            </p>
          ) : null}
        </form>
        <footer className="flex items-end justify-between gap-3">
          <div className="flex flex-col gap-1 text-sm font-bold">
            <Tally days={days} />
            <span>{type.name}</span>
          </div>
          <p role="status" className="flex-1 pb-0.5 text-center text-sm text-muted">
            {updateCard.isPending ? "Saving…" : dirty ? "Not saved yet" : saved ? "Saved." : ""}
          </p>
          <button type="button" ref={turnButton} className="turn-over" onClick={() => turn("back")}>
            Turn over
          </button>
        </footer>
      </BigNote>
    );
  }

  return (
    <BigNote key="back" paper={type.paper} tags={cardTags} people={people}>
      <div className="flex items-center justify-between gap-3">
        <button type="button" ref={turnButton} className="link" onClick={() => turn("front")}>
          Turn back
        </button>
        {closeButton}
      </div>
      {notices}
      <div className="-mx-2 flex min-h-0 flex-1 flex-col gap-4 overflow-y-auto px-2 pb-1">
        {boardName ? (
          <p className="font-marker text-lg font-bold">
            {days === null
              ? `In "${boardName}"`
              : days === 0
                ? `In "${boardName}" since today`
                : `In "${boardName}" for ${days} ${days === 1 ? "day" : "days"}`}
          </p>
        ) : null}

        {people.length > 0 ? (
          <p className="text-sm font-bold">Worked on by {namesOf(people)}.</p>
        ) : null}

        <fieldset>
          <legend className="mb-2 text-sm font-bold">Paper</legend>
          <div className="flex flex-wrap gap-3">
            {types.map((option) => (
              <label key={option.key} className={`swatch paper paper-${option.paper}`}>
                <input
                  type="radio"
                  name="card_type"
                  value={option.key}
                  checked={type.key === option.key}
                  onChange={() => {
                    edit((current) => ({ ...current, type: option.key }));
                    setSaved(false);
                    void save();
                  }}
                  className="sr-only"
                />
                {option.name}
              </label>
            ))}
          </div>
        </fieldset>

        {tags.length > 0 ? (
          <fieldset>
            <legend className="mb-2 text-sm font-bold">Tags</legend>
            <div className="flex flex-wrap gap-2">
              {tags.map((tag) => (
                <label key={tag.key} className={`tag-chip tag-colour tag-${tag.colour}`}>
                  <input
                    type="checkbox"
                    checked={isOn(tag.key)}
                    disabled={!isOn(tag.key) && cardTags.length >= TAGS_PER_CARD}
                    onChange={(event) => void toggleTag(tag.key, event.target.checked)}
                    className="sr-only"
                  />
                  {tag.name}
                </label>
              ))}
            </div>
            {cardTags.length >= TAGS_PER_CARD ? (
              <p className="mt-1 text-sm text-muted">{TAGS_PER_CARD} tags is the most.</p>
            ) : null}
          </fieldset>
        ) : (
          <p className="text-sm text-muted">
            No tags yet. Make one with “Edit tags” under the board.
          </p>
        )}

        <MoveCardSection
          card={card}
          boards={boards}
          busy={updateCard.isPending}
          onMoved={(version, boardId) => {
            // Only if the writing was current. Else the next save must still conflict.
            edit((current) =>
              current.base.version === version - 1
                ? { ...current, base: { ...current.base, version, board_id: boardId } }
                : current,
            );
          }}
        />

        <section
          aria-labelledby={historyId}
          className="flex flex-col gap-2 border-t-2 border-ink/25 pt-4"
        >
          <h3 id={historyId} className="font-marker text-lg font-bold">
            Where it has been
          </h3>
          {history.isPending ? (
            <p role="status" aria-label="Loading history" className="text-sm text-muted">
              Loading history…
            </p>
          ) : null}
          {history.isError ? (
            <div className="flex flex-col items-start gap-2">
              <p role="alert" className="alert-strip">
                Could not load the history.
              </p>
              <button type="button" className="btn" onClick={() => void history.refetch()}>
                Retry history
              </button>
            </div>
          ) : null}
          {history.isSuccess ? (
            history.data.length === 0 ? (
              <p className="text-sm text-muted">No history yet.</p>
            ) : (
              <ol
                aria-label="Card history"
                className="ml-1.5 flex flex-col gap-3 border-l-2 border-ink pl-4"
              >
                {history.data.map((event) => (
                  <li key={event.id} className="relative flex flex-col gap-1 text-sm">
                    <span
                      aria-hidden="true"
                      className="absolute top-1.5 -left-[22px] h-2.5 w-2.5 rounded-full bg-ink"
                    />
                    <span>{describeCardEvent(event)}</span>
                    <LocalTime iso={event.created_at} />
                  </li>
                ))}
              </ol>
            )
          ) : null}
        </section>

        <div className="border-t-2 border-ink/25 pt-4">
          <ConfirmButton
            label="Delete"
            question={`Delete "${card.card_name}"?`}
            confirmLabel="Delete card"
            pending={deleteCard.isPending}
            onConfirm={() => {
              void handleDelete();
            }}
          />
        </div>
      </div>
    </BigNote>
  );
}

function MoveCardSection({
  card,
  boards,
  busy,
  onMoved,
}: {
  card: Card;
  boards: Board[];
  /** Writing that is still being saved would make the move out of date. */
  busy: boolean;
  onMoved: (version: number, boardId: string) => void;
}) {
  const id = useId();
  const boardSelectId = `${id}-board`;
  const placeSelectId = `${id}-place`;
  const titleId = `${id}-move`;
  const moves = useKanbanMovesContext();
  const [boardId, setBoardId] = useState(card.board_id);
  const [afterId, setAfterId] = useState("");

  if (!moves || boards.length === 0) return null;

  const selectedBoardId = boards.some((board) => board.id === boardId) ? boardId : card.board_id;
  const targetBoard = boards.find((board) => board.id === selectedBoardId) ?? boards[0];
  if (!targetBoard) return null;

  const places = targetBoard.cards.filter((item) => item.id !== card.id);
  const selectedAfterId = places.some((item) => item.id === afterId) ? afterId : "";
  const targetBoardId = targetBoard.id;
  const pending = moves.pendingCardIds.has(card.id);
  const unchanged = isSameCardPlacement(
    boards,
    card.id,
    targetBoardId,
    selectedAfterId === "" ? null : selectedAfterId,
  );

  async function handleMove() {
    const moved = await moves?.moveCard(
      card.id,
      targetBoardId,
      selectedAfterId === "" ? null : selectedAfterId,
    );
    if (moved) {
      setBoardId(targetBoardId);
      setAfterId("");
      onMoved(moved.version, moved.boardId);
    }
  }

  return (
    <section
      aria-labelledby={titleId}
      className="flex flex-col gap-2 border-t-2 border-ink/25 pt-4"
    >
      <h3 id={titleId} className="font-marker text-lg font-bold">
        Move card
      </h3>
      <div className="flex flex-col gap-1">
        <label htmlFor={boardSelectId} className="text-sm font-medium">
          Move to board
        </label>
        <select
          id={boardSelectId}
          value={targetBoard.id}
          onChange={(event) => {
            setBoardId(event.target.value);
            setAfterId("");
          }}
          disabled={pending}
          className="line-field"
        >
          {boards.map((board) => (
            <option key={board.id} value={board.id}>
              {board.board_name}
            </option>
          ))}
        </select>
      </div>
      <div className="flex flex-col gap-1">
        <label htmlFor={placeSelectId} className="text-sm font-medium">
          Place after
        </label>
        <select
          id={placeSelectId}
          value={selectedAfterId}
          onChange={(event) => setAfterId(event.target.value)}
          disabled={pending}
          className="line-field"
        >
          <option value="">First</option>
          {places.map((item) => (
            <option key={item.id} value={item.id}>
              {`After "${item.card_name}"`}
            </option>
          ))}
        </select>
      </div>
      <button
        type="button"
        className="btn self-start"
        disabled={pending || busy || unchanged}
        onClick={() => void handleMove()}
      >
        {pending ? "Moving…" : "Move card"}
      </button>
    </section>
  );
}
