import {
  Component,
  ElementRef,
  EventEmitter,
  Input,
  Output,
  ViewChild,
} from '@angular/core';

export interface MinimapRacer {
  userId: string;
  name: string;
  dist: number;
  color: string;
  isSelf: boolean;
}

export interface MinimapFrame {
  racers: MinimapRacer[];
  targetDistance: number;
  followedId: string;
  /** Fenêtre visible de la caméra, en mètres */
  viewStartM: number;
  viewEndM: number;
}

/**
 * Mini-map tactique : 0 m → raceDistance sur toute la largeur.
 * Dessinée de façon impérative (render) depuis la boucle d'animation du canevas
 * afin de ne pas dépendre de la détection de changements d'Angular.
 */
@Component({
  selector: 'app-race-minimap',
  standalone: true,
  template: `<canvas #mapCanvas class="minimap-canvas" (click)="onClick($event)"></canvas>`,
  styles: [`
    :host {
      display: block;
      position: absolute;
      inset-inline: 0;
      top: 0;
      z-index: 6;
    }
    :host.is-vertical {
      inset-inline: auto 0;
      top: 0;
      bottom: 0;
      right: 0;
    }
    .minimap-canvas {
      display: block;
      inline-size: 100%;
      block-size: 100%;
      touch-action: manipulation;
      cursor: pointer;
    }
  `],
})
export class RaceMinimapComponent {
  @ViewChild('mapCanvas', { static: true }) canvasRef!: ElementRef<HTMLCanvasElement>;
  @Input() heightPx = 44;
  @Input() vertical = false;
  @Input() widthPx = 40;
  @Output() racerSelect = new EventEmitter<string>();

  /** Rayon de capture tactile autour d'un point (px CSS) */
  static readonly HIT_RADIUS_PX = 22;

  private last: MinimapFrame | null = null;
  private cssW = 0;
  private cssH = 0;

  /** Position X (px CSS) d'une distance sur la mini-map horizontale */
  static distToX(distM: number, targetM: number, width: number, pad: number): number {
    const t = targetM > 0 ? Math.min(1, Math.max(0, distM / targetM)) : 0;
    return pad + t * Math.max(1, width - pad * 2);
  }

  /** Position Y (px CSS) d'une distance sur la mini-map verticale (0 m en bas, arrivée en haut) */
  static distToY(distM: number, targetM: number, height: number, pad: number): number {
    const t = targetM > 0 ? Math.min(1, Math.max(0, distM / targetM)) : 0;
    return height - pad - t * Math.max(1, height - pad * 2);
  }

  /** Retourne le coureur le plus proche de pos (dans le rayon tactile), sinon null */
  static pickRacer(frame: MinimapFrame, pos: number, axisLen: number, pad: number, vertical = false): string | null {
    let best: string | null = null;
    let bestD = RaceMinimapComponent.HIT_RADIUS_PX;
    for (const r of frame.racers) {
      const coord = vertical
        ? RaceMinimapComponent.distToY(r.dist, frame.targetDistance, axisLen, pad)
        : RaceMinimapComponent.distToX(r.dist, frame.targetDistance, axisLen, pad);
      const d = Math.abs(coord - pos);
      if (d <= bestD) {
        bestD = d;
        best = r.userId;
      }
    }
    return best;
  }

  private static readonly PAD = 14;

  onClick(event: MouseEvent): void {
    if (!this.last) return;
    const rect = this.canvasRef.nativeElement.getBoundingClientRect();
    const id = this.vertical
      ? RaceMinimapComponent.pickRacer(this.last, event.clientY - rect.top, rect.height, RaceMinimapComponent.PAD, true)
      : RaceMinimapComponent.pickRacer(this.last, event.clientX - rect.left, rect.width, RaceMinimapComponent.PAD, false);
    if (id) {
      event.stopPropagation();
      this.racerSelect.emit(id);
    }
  }

  render(frame: MinimapFrame, width: number, heightOverride?: number): void {
    const canvas = this.canvasRef?.nativeElement;
    if (!canvas) return;
    this.last = frame;
    const w = this.vertical ? this.widthPx : width;
    const h = this.vertical ? (heightOverride ?? Math.max(120, width)) : this.heightPx;
    const dpr = typeof window !== 'undefined' ? Math.min(window.devicePixelRatio || 1, 2.5) : 1;
    if (this.cssW !== w || this.cssH !== h) {
      this.cssW = w;
      this.cssH = h;
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    if (this.vertical) {
      this.renderVertical(ctx, frame, w, h);
      return;
    }

    const pad = RaceMinimapComponent.PAD;
    const isCompactBar = h <= 38;
    const trackY = isCompactBar ? Math.round(h * 0.70) : Math.round(h * 0.62);
    const barHalfH = isCompactBar ? 8 : 11;
    const toX = (d: number) => RaceMinimapComponent.distToX(d, frame.targetDistance, w, pad);

    // Fond de la barre
    ctx.fillStyle = 'rgba(6, 13, 29, 0.88)';
    ctx.fillRect(0, 0, w, h);
    ctx.strokeStyle = 'rgba(0, 240, 255, 0.35)';
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0, h - 0.5);
    ctx.lineTo(w, h - 0.5);
    ctx.stroke();

    // Rail 0 m → arrivée
    ctx.strokeStyle = 'rgba(0, 240, 255, 0.28)';
    ctx.lineWidth = 3;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(toX(0), trackY);
    ctx.lineTo(toX(frame.targetDistance), trackY);
    ctx.stroke();

    // Fenêtre visible de la caméra
    const vx0 = toX(frame.viewStartM);
    const vx1 = toX(frame.viewEndM);
    ctx.fillStyle = 'rgba(0, 240, 255, 0.14)';
    ctx.strokeStyle = 'rgba(0, 240, 255, 0.75)';
    ctx.lineWidth = 1.2;
    ctx.fillRect(vx0, trackY - barHalfH, Math.max(4, vx1 - vx0), barHalfH * 2);
    ctx.strokeRect(vx0 + 0.5, trackY - barHalfH + 0.5, Math.max(4, vx1 - vx0) - 1, barHalfH * 2 - 1);

    // Arrivée (damier simplifié)
    const fx = toX(frame.targetDistance);
    ctx.fillStyle = '#ffe600';
    ctx.fillRect(fx - 1.5, trackY - barHalfH, 3, barHalfH * 2);

    // Départ
    ctx.fillStyle = '#cbd5e1';
    ctx.fillRect(toX(0) - 1.5, trackY - barHalfH, 3, barHalfH * 2);

    // Graduations 500 m
    ctx.font = '600 9px monospace';
    ctx.fillStyle = 'rgba(226, 232, 240, 0.55)';
    ctx.textAlign = 'center';
    for (let m = 500; m < frame.targetDistance; m += 500) {
      const gx = toX(m);
      ctx.fillRect(gx - 0.5, trackY - (isCompactBar ? 4 : 5), 1, isCompactBar ? 8 : 10);
      if (frame.targetDistance >= 1000 && w > 300 && !isCompactBar) {
        ctx.fillText(`${m}`, gx, h - 3);
      }
    }

    // Coureurs (le suivi est dessiné en dernier, par-dessus)
    const ordered = [...frame.racers].sort((a, b) =>
      (a.userId === frame.followedId ? 1 : 0) - (b.userId === frame.followedId ? 1 : 0)
    );
    for (const r of ordered) {
      const x = toX(r.dist);
      const followed = r.userId === frame.followedId;
      const radius = isCompactBar
        ? (followed ? 5.5 : r.isSelf ? 4.8 : 4)
        : (followed ? 7 : r.isSelf ? 6 : 5);
      if (followed) {
        ctx.save();
        ctx.shadowColor = '#00f0ff';
        ctx.shadowBlur = isCompactBar ? 7 : 10;
        ctx.strokeStyle = '#00f0ff';
        ctx.lineWidth = isCompactBar ? 1.6 : 2;
        ctx.beginPath();
        ctx.arc(x, trackY, radius + (isCompactBar ? 2.2 : 3), 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
      }
      ctx.fillStyle = r.isSelf ? '#00e5ff' : r.color;
      ctx.beginPath();
      ctx.arc(x, trackY, radius, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = '#ffffff';
      ctx.lineWidth = 1.2;
      ctx.stroke();
    }

    // Nom du kayak suivi (placé nettement au-dessus du marqueur, sans chevauchement)
    const fb = frame.racers.find((r) => r.userId === frame.followedId);
    if (fb) {
      const x = toX(fb.dist);
      const label = fb.name.length > 14 ? fb.name.slice(0, 13) + '…' : fb.name;
      ctx.font = isCompactBar ? '700 9.5px sans-serif' : '700 10px sans-serif';
      ctx.fillStyle = '#00f0ff';
      const labelY = isCompactBar ? 10 : 11;
      if (x < w * 0.2) {
        ctx.textAlign = 'left';
        ctx.fillText(label, Math.max(12, x + 11), labelY);
      } else if (x > w * 0.8) {
        ctx.textAlign = 'right';
        ctx.fillText(label, Math.min(w - 12, x - 11), labelY);
      } else {
        ctx.textAlign = 'center';
        ctx.fillText(label, x, labelY);
      }
    }
  }

  private renderVertical(ctx: CanvasRenderingContext2D, frame: MinimapFrame, w: number, h: number): void {
    const pad = RaceMinimapComponent.PAD;
    const trackX = Math.round(w * 0.56);
    const toY = (d: number) => RaceMinimapComponent.distToY(d, frame.targetDistance, h, pad);

    // Fond de la barre verticale à droite
    ctx.fillStyle = 'rgba(6, 13, 29, 0.88)';
    ctx.fillRect(0, 0, w, h);
    ctx.strokeStyle = 'rgba(0, 240, 255, 0.35)';
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0.5, 0);
    ctx.lineTo(0.5, h);
    ctx.stroke();

    // Rail 0 m (bas) → arrivée (haut)
    ctx.strokeStyle = 'rgba(0, 240, 255, 0.28)';
    ctx.lineWidth = 3;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(trackX, toY(0));
    ctx.lineTo(trackX, toY(frame.targetDistance));
    ctx.stroke();

    // Fenêtre visible de la caméra
    const vyTop = toY(frame.viewEndM);
    const vyBot = toY(frame.viewStartM);
    const rectH = Math.max(6, vyBot - vyTop);
    ctx.fillStyle = 'rgba(0, 240, 255, 0.14)';
    ctx.strokeStyle = 'rgba(0, 240, 255, 0.75)';
    ctx.lineWidth = 1.2;
    ctx.fillRect(trackX - 10, vyTop, 20, rectH);
    ctx.strokeRect(trackX - 10 + 0.5, vyTop + 0.5, 19, Math.max(4, rectH - 1));

    // Arrivée (haut)
    const fy = toY(frame.targetDistance);
    ctx.fillStyle = '#ffe600';
    ctx.fillRect(trackX - 10, fy - 1.5, 20, 3);

    // Départ (bas)
    const sy = toY(0);
    ctx.fillStyle = '#cbd5e1';
    ctx.fillRect(trackX - 10, sy - 1.5, 20, 3);

    // Graduations 500 m
    ctx.fillStyle = 'rgba(226, 232, 240, 0.55)';
    for (let m = 500; m < frame.targetDistance; m += 500) {
      const gy = toY(m);
      ctx.fillRect(trackX - 5, gy - 0.5, 10, 1);
    }

    // Coureurs
    const ordered = [...frame.racers].sort((a, b) =>
      (a.userId === frame.followedId ? 1 : 0) - (b.userId === frame.followedId ? 1 : 0)
    );
    for (const r of ordered) {
      const y = toY(r.dist);
      const followed = r.userId === frame.followedId;
      const radius = followed ? 6.5 : r.isSelf ? 5.5 : 4.5;
      if (followed) {
        ctx.save();
        ctx.shadowColor = '#00f0ff';
        ctx.shadowBlur = 10;
        ctx.strokeStyle = '#00f0ff';
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.arc(trackX, y, radius + 2.5, 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
      }
      ctx.fillStyle = r.isSelf ? '#00e5ff' : r.color;
      ctx.beginPath();
      ctx.arc(trackX, y, radius, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = '#ffffff';
      ctx.lineWidth = 1.1;
      ctx.stroke();
    }
  }
}
