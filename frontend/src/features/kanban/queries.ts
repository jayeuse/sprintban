import { queryOptions, useMutation, useQueryClient } from "@tanstack/react-query";

import {
  createBoard,
  createKanban,
  deleteBoard,
  deleteKanban,
  getKanban,
  KanbanApiError,
  listKanbans,
  renameBoard,
  renameKanban,
  setBoardDone,
} from "./api";

export const kanbanKeys = {
  all: ["kanban"] as const,
  list: () => [...kanbanKeys.all, "list"] as const,
  detail: (id: string) => [...kanbanKeys.all, "detail", id] as const,
};

export const kanbanListQuery = queryOptions({
  queryKey: kanbanKeys.list(),
  queryFn: () => listKanbans(),
});

export const kanbanDetailQuery = (id: string) =>
  queryOptions({
    queryKey: kanbanKeys.detail(id),
    queryFn: () => getKanban(id),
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
