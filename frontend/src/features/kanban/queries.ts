import { queryOptions, useMutation, useQuery, useQueryClient } from "@tanstack/react-query";

import {
  createBoard,
  createCard,
  createCardTag,
  createCardType,
  createKanban,
  deleteBoard,
  deleteCard,
  deleteCardTag,
  deleteCardType,
  deleteKanban,
  getKanban,
  getMyProfile,
  KanbanApiError,
  listCardEvents,
  listKanbans,
  listPeople,
  renameBoard,
  renameKanban,
  setBoardDone,
  setCardTag,
  updateCard,
  updateCardTag,
  updateCardType,
} from "./api";
import type { TagColour } from "./card-tags";
import type { Paper } from "./card-types";
import type { Person } from "./people";

export const kanbanKeys = {
  all: ["kanban"] as const,
  list: () => [...kanbanKeys.all, "list"] as const,
  detail: (id: string) => [...kanbanKeys.all, "detail", id] as const,
};

export const cardKeys = {
  all: ["card"] as const,
  history: (id: string) => [...cardKeys.all, "history", id] as const,
};

export const peopleKeys = {
  all: ["people"] as const,
  list: () => [...peopleKeys.all, "list"] as const,
  me: () => [...peopleKeys.all, "me"] as const,
};

export const peopleQuery = queryOptions({
  queryKey: peopleKeys.list(),
  queryFn: () => listPeople(),
});

export const myProfileQuery = queryOptions({
  queryKey: peopleKeys.me(),
  queryFn: () => getMyProfile(),
});

export const kanbanListQuery = queryOptions({
  queryKey: kanbanKeys.list(),
  queryFn: () => listKanbans(),
});

export const kanbanDetailQuery = (id: string) =>
  queryOptions({
    queryKey: kanbanKeys.detail(id),
    queryFn: () => getKanban(id),
  });

export const cardHistoryQuery = (id: string) =>
  queryOptions({
    queryKey: cardKeys.history(id),
    queryFn: () => listCardEvents(id),
  });

function useInvalidateKanbans() {
  const queryClient = useQueryClient();
  return () => queryClient.invalidateQueries({ queryKey: kanbanKeys.all });
}

export function useCreateKanban() {
  const invalidate = useInvalidateKanbans();
  return useMutation({
    mutationFn: (name: string) => createKanban(name),
    onSuccess: invalidate,
  });
}

export function useRenameKanban() {
  const invalidate = useInvalidateKanbans();
  return useMutation({
    mutationFn: ({ id, name }: { id: string; name: string }) => renameKanban(id, name),
    onSuccess: invalidate,
  });
}

export function useDeleteKanban() {
  const invalidate = useInvalidateKanbans();
  return useMutation({
    mutationFn: (id: string) => deleteKanban(id),
    onSuccess: invalidate,
  });
}

export function useCreateBoard() {
  const invalidate = useInvalidateKanbans();
  return useMutation({
    mutationFn: ({ kanbanId, name }: { kanbanId: string; name: string }) =>
      createBoard(kanbanId, name),
    onSuccess: invalidate,
  });
}

export function useRenameBoard() {
  const invalidate = useInvalidateKanbans();
  return useMutation({
    mutationFn: ({ id, name }: { id: string; name: string }) => renameBoard(id, name),
    onSuccess: invalidate,
  });
}

export function useSetBoardDone() {
  const invalidate = useInvalidateKanbans();
  return useMutation({
    mutationFn: ({ id, done }: { id: string; done: boolean }) => setBoardDone(id, done),
    onSuccess: invalidate,
  });
}

export function useDeleteBoard() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: (id: string) => deleteBoard(id),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: kanbanKeys.all }),
    onError: (error) => {
      // The board is already gone, so show the current server state.
      if (error instanceof KanbanApiError && error.code === "SB001") {
        void queryClient.invalidateQueries({ queryKey: kanbanKeys.all });
      }
    },
  });
}

export function useCreateCard() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: ({ boardId, name }: { boardId: string; name: string }) => createCard(boardId, name),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: kanbanKeys.all }),
    onError: (error) => {
      // The board is gone, so show the current server state.
      if (error instanceof KanbanApiError && error.code === "SB001") {
        void queryClient.invalidateQueries({ queryKey: kanbanKeys.all });
      }
    },
  });
}

export function useUpdateCard() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: ({
      id,
      version,
      name,
      description,
      cardType,
    }: {
      id: string;
      version: number;
      name: string;
      description: string;
      cardType?: string;
    }) => updateCard({ id, version, name, description, cardType }),
    onSuccess: async (_version, variables) => {
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: kanbanKeys.all }),
        queryClient.invalidateQueries({ queryKey: cardKeys.history(variables.id) }),
      ]);
    },
    onError: (error, variables) => {
      // A stale version or a gone card: show the current server state next to the typed text.
      if (error instanceof KanbanApiError && (error.code === "SB003" || error.code === "SB001")) {
        void queryClient.invalidateQueries({ queryKey: kanbanKeys.all });
        void queryClient.invalidateQueries({ queryKey: cardKeys.history(variables.id) });
      }
    },
  });
}

export function useDeleteCard() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: (id: string) => deleteCard(id),
    onSuccess: async (_result, id) => {
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: kanbanKeys.all }),
        queryClient.invalidateQueries({ queryKey: cardKeys.history(id) }),
      ]);
    },
    onError: (error) => {
      if (error instanceof KanbanApiError && error.code === "SB001") {
        void queryClient.invalidateQueries({ queryKey: kanbanKeys.all });
      }
    },
  });
}

/** A removed label changes cards, which their history records. */
function useLabelRefresh() {
  const queryClient = useQueryClient();
  return () =>
    Promise.all([
      queryClient.invalidateQueries({ queryKey: kanbanKeys.all }),
      queryClient.invalidateQueries({ queryKey: cardKeys.all }),
    ]);
}

/** Adds, changes and removes the kinds of work of one kanban. */
export function useCardTypeActions(kanbanId: string) {
  const options = { onSuccess: useLabelRefresh() };
  const create = useMutation({
    mutationFn: ({ name, paper }: { name: string; paper: Paper }) =>
      createCardType(kanbanId, name, paper),
    ...options,
  });
  const update = useMutation({
    mutationFn: ({ key, name, paper }: { key: string; name: string; paper: Paper }) =>
      updateCardType(kanbanId, key, name, paper),
    ...options,
  });
  const remove = useMutation({
    mutationFn: (key: string) => deleteCardType(kanbanId, key),
    ...options,
  });
  return { create, update, remove };
}

/** Adds, changes and removes the tags of one kanban. */
export function useCardTagActions(kanbanId: string) {
  const options = { onSuccess: useLabelRefresh() };
  const create = useMutation({
    mutationFn: ({ name, colour }: { name: string; colour: TagColour }) =>
      createCardTag(kanbanId, name, colour),
    ...options,
  });
  const update = useMutation({
    mutationFn: ({ key, name, colour }: { key: string; name: string; colour: TagColour }) =>
      updateCardTag(kanbanId, key, name, colour),
    ...options,
  });
  const remove = useMutation({
    mutationFn: (key: string) => deleteCardTag(kanbanId, key),
    ...options,
  });
  return { create, update, remove };
}

export function useSetCardTag() {
  const refresh = useLabelRefresh();
  return useMutation({
    mutationFn: ({ cardId, tagId, on }: { cardId: string; tagId: string; on: boolean }) =>
      setCardTag(cardId, tagId, on),
    // Also after a failure: a gone card or tag must leave the screen.
    onSettled: refresh,
  });
}

/**
 * Who to pin, by id. Nobody, until a second person has worked in the kanban: with one person
 * every note would carry the same pin.
 */
export function usePins(workerIds: string[]): (ids: string[]) => Person[] {
  const several = new Set(workerIds).size > 1;
  const query = useQuery({ ...peopleQuery, enabled: several });
  return (ids) =>
    several ? ids.flatMap((id) => query.data?.find((person) => person.id === id) ?? []) : [];
}
