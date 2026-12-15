import { Injectable, signal } from '@angular/core';

export type NotificationToastKind = 'info' | 'warning' | 'success';

export interface NotificationToastItem {
  id: number;
  kind: NotificationToastKind;
  title: string;
  body: string;
  actionTab?: 'join' | 'duels';
}

@Injectable({
  providedIn: 'root'
})
export class NotificationToastService {
  private nextId = 1;
  private timers = new Map<number, ReturnType<typeof setTimeout>>();
  public readonly toasts = signal<NotificationToastItem[]>([]);

  public show(
    toast: Omit<NotificationToastItem, 'id'>,
    durationMs = 5500
  ): number {
    const id = this.nextId++;
    const item: NotificationToastItem = { id, ...toast };
    this.toasts.update((list) => [...list.slice(-2), item]);

    if (durationMs > 0) {
      const timer = setTimeout(() => this.dismiss(id), durationMs);
      this.timers.set(id, timer);
    }
    return id;
  }

  public dismiss(id: number): void {
    const timer = this.timers.get(id);
    if (timer) {
      clearTimeout(timer);
      this.timers.delete(id);
    }
    this.toasts.update((list) => list.filter((t) => t.id !== id));
  }

  public clearAll(): void {
    for (const timer of this.timers.values()) {
      clearTimeout(timer);
    }
    this.timers.clear();
    this.toasts.set([]);
  }
}
