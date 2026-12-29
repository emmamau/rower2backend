import {
  Component,
  Input,
  Output,
  EventEmitter,
  ViewEncapsulation,
  OnChanges,
  OnDestroy,
  SimpleChanges,
  ViewChild,
  ElementRef
} from '@angular/core';
import { CommonModule } from '@angular/common';
import { Chart, registerables } from 'chart.js';
import { I18nService } from '../../../services/i18n.service';
import { StravaService } from '../../../services/strava.service';
import {
  CoachingAnalyticsResult,
  CoachingInsightItem,
  CoachingSessionTarget,
  computeCoachingInsights
} from '../../../utils/coaching-analytics.util';

Chart.register(...registerables);

export type StatsTab = 'overview' | 'lastRace' | 'category' | 'coaching';
export type AggregatePeriod = 'weekly' | 'monthly' | 'annual';
export type AggregateMetricGroup = 'volume' | 'performance' | 'physiology';

@Component({
  selector: 'app-statistics-modal',
  standalone: true,
  imports: [CommonModule],
  templateUrl: './statistics-modal.component.html',
  styleUrls: ['./statistics-modal.component.css'],
  encapsulation: ViewEncapsulation.None
})
export class StatisticsModalComponent implements OnChanges, OnDestroy {
  @Input() isStatisticsModalOpen = false;
  @Input() userStatisticsData: any = null;
  @Input() isLoadingStatistics = false;
  @Input() statisticsError = '';
  @Input() isRegisteredUser = false;

  @Output() closeStatisticsModalRequest = new EventEmitter<void>();
  @Output() openSubscriptionModalRequest = new EventEmitter<void>();
  @Output() openAccountLoginRequest = new EventEmitter<void>();
  @Output() filterDemographicChange = new EventEmitter<boolean>();

  @ViewChild('aggregatesCanvas') aggregatesCanvas?: ElementRef<HTMLCanvasElement>;
  @ViewChild('lastRacePowerHrCanvas') lastRacePowerHrCanvas?: ElementRef<HTMLCanvasElement>;
  @ViewChild('lastRaceSpeedPaceCanvas') lastRaceSpeedPaceCanvas?: ElementRef<HTMLCanvasElement>;
  @ViewChild('lastRaceEnergyWorkCanvas') lastRaceEnergyWorkCanvas?: ElementRef<HTMLCanvasElement>;
  @ViewChild('categoryCompareCanvas') categoryCompareCanvas?: ElementRef<HTMLCanvasElement>;

  activeTab: StatsTab = 'overview';
  aggregatePeriod: AggregatePeriod = 'weekly';
  aggregateGroup: AggregateMetricGroup = 'volume';
  filterDemographic = false;
  coachingInsights: CoachingAnalyticsResult | null = null;

  private charts: Chart[] = [];
  stravaUploadingIds = new Set<string>();
  stravaUploadedIds = new Set<string>();
  stravaUploadErrors = new Map<string, string>();

  constructor(
    public i18n: I18nService,
    public stravaService: StravaService
  ) {}

  isActivitySyncedToStrava(act: any): boolean {
    const aid = String(act?.activityId || act?.id || '');
    return Boolean(
      act?.stravaActivityId ||
      act?.stravaUploadStatus === 'synced' ||
      act?.stravaUploadStatus === 'processing' ||
      (aid && this.stravaUploadedIds.has(aid))
    );
  }

  onUploadActivityToStrava(act: any): void {
    const aid = String(act?.activityId || act?.id || '').trim();
    if (!aid || this.stravaUploadingIds.has(aid) || this.isActivitySyncedToStrava(act)) return;
    this.stravaUploadingIds.add(aid);
    this.stravaUploadErrors.delete(aid);
    this.stravaService.uploadActivity(aid).subscribe({
      next: (res) => {
        this.stravaUploadingIds.delete(aid);
        if (res?.success) {
          this.stravaUploadedIds.add(aid);
          act.stravaUploadStatus = 'synced';
          if (res.stravaActivityId) act.stravaActivityId = res.stravaActivityId;
        } else {
          this.stravaUploadErrors.set(aid, res?.error || res?.message || this.i18n.t('STRAVA_UPLOAD_ERR'));
        }
      },
      error: (err) => {
        this.stravaUploadingIds.delete(aid);
        this.stravaUploadErrors.set(aid, err?.error?.message || this.i18n.t('STRAVA_UPLOAD_ERR'));
      }
    });
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (changes['userStatisticsData']) {
      this.recomputeCoachingInsights();
    }
    if (
      changes['userStatisticsData'] ||
      changes['isStatisticsModalOpen'] ||
      changes['isLoadingStatistics']
    ) {
      if (this.isStatisticsModalOpen && this.userStatisticsData && !this.isLoadingStatistics) {
        this.scheduleChartRender();
      } else if (!this.isStatisticsModalOpen) {
        this.destroyCharts();
      }
    }
  }

  private recomputeCoachingInsights(): void {
    const data = this.userStatisticsData;
    if (!data) {
      this.coachingInsights = null;
      return;
    }
    this.coachingInsights = computeCoachingInsights(data.summary, data.activities);
  }

  getMergedStrengths(): CoachingInsightItem[] {
    const backend: CoachingInsightItem[] = Array.isArray(this.userStatisticsData?.coaching?.strengths)
      ? this.userStatisticsData.coaching.strengths
      : [];
    const local = this.coachingInsights?.strengths ?? [];
    const seen = new Set(backend.map((item) => item.code));
    return [...backend, ...local.filter((item) => !seen.has(item.code))];
  }

  getMergedImprovements(): CoachingInsightItem[] {
    const backend: CoachingInsightItem[] = Array.isArray(this.userStatisticsData?.coaching?.improvements)
      ? this.userStatisticsData.coaching.improvements
      : [];
    const local = this.coachingInsights?.improvements ?? [];
    const seen = new Set(backend.map((item) => item.code));
    return [...backend, ...local.filter((item) => !seen.has(item.code))];
  }

  getEffectiveNextSession(): (CoachingSessionTarget & { targetHrMin?: number | null; targetHrMax?: number | null }) | null {
    const backend = this.userStatisticsData?.coaching?.nextSession;
    if (backend && backend.focusCode) return backend;
    return this.coachingInsights?.fallbackSession ?? null;
  }

  formatSignedDelta(val: number | null | undefined): string {
    if (val === null || val === undefined || !Number.isFinite(val)) return '—';
    const sign = val > 0 ? '+' : '';
    return `${sign}${val.toFixed(1)}`;
  }

  ngOnDestroy(): void {
    this.destroyCharts();
  }

  setTab(tab: StatsTab): void {
    this.activeTab = tab;
    this.scheduleChartRender();
  }

  setAggregatePeriod(period: AggregatePeriod): void {
    this.aggregatePeriod = period;
    this.scheduleChartRender();
  }

  setAggregateGroup(group: AggregateMetricGroup): void {
    this.aggregateGroup = group;
    this.scheduleChartRender();
  }

  toggleDemographicFilter(checked: boolean): void {
    this.filterDemographic = checked;
    this.filterDemographicChange.emit(checked);
  }

  private destroyCharts(): void {
    for (const c of this.charts) {
      try {
        c.destroy();
      } catch {}
    }
    this.charts = [];
  }

  private scheduleChartRender(): void {
    if (typeof window === 'undefined' || typeof document === 'undefined') return;
    setTimeout(() => this.renderActiveCharts(), 30);
  }

  private renderActiveCharts(): void {
    this.destroyCharts();
    const data = this.userStatisticsData;
    if (!data || !data.isSubscriber || !this.isStatisticsModalOpen) return;

    if (this.activeTab === 'overview') {
      this.renderAggregatesChart(data);
    } else if (this.activeTab === 'lastRace') {
      this.renderLastRaceCharts(data);
    } else if (this.activeTab === 'category') {
      this.renderCategoryChart(data);
    }
  }

  private renderAggregatesChart(data: any): void {
    const canvas = this.aggregatesCanvas?.nativeElement;
    if (!canvas) return;
    const rows: any[] = data?.aggregates?.[this.aggregatePeriod] || [];
    if (!rows.length) return;

    const labels = rows.map((r) => r.label);
    let datasets: any[] = [];
    let scales: any = {
      x: { ticks: { color: '#94a3b8' }, grid: { color: 'rgba(148,163,184,0.1)' } },
      y: { ticks: { color: '#cbd5e1' }, grid: { color: 'rgba(148,163,184,0.12)' } }
    };

    if (this.aggregateGroup === 'volume') {
      datasets = [
        {
          label: this.i18n.t('STATS_CHART_DIST_KM'),
          data: rows.map((r) => Number(((r.totalDistanceMeters || 0) / 1000).toFixed(2))),
          backgroundColor: 'rgba(56, 189, 248, 0.72)',
          borderColor: '#38bdf8',
          borderWidth: 1,
          yAxisID: 'y'
        },
        {
          label: this.i18n.t('STATS_CHART_CALORIES'),
          data: rows.map((r) => r.totalCaloriesKcal || 0),
          type: 'line',
          borderColor: '#f97316',
          backgroundColor: 'rgba(249, 115, 22, 0.2)',
          tension: 0.3,
          yAxisID: 'y1'
        },
        {
          label: this.i18n.t('STATS_CHART_WORK_KJ'),
          data: rows.map((r) => r.totalWorkKj || 0),
          type: 'line',
          borderColor: '#a855f7',
          backgroundColor: 'rgba(168, 85, 247, 0.2)',
          tension: 0.3,
          yAxisID: 'y1'
        }
      ];
      scales = {
        x: scales.x,
        y: { position: 'left', ticks: { color: '#38bdf8' }, grid: { color: 'rgba(148,163,184,0.12)' } },
        y1: { position: 'right', ticks: { color: '#fb923c' }, grid: { drawOnChartArea: false } }
      };
    } else if (this.aggregateGroup === 'performance') {
      datasets = [
        {
          label: this.i18n.t('STATS_CHART_POWER_W'),
          data: rows.map((r) => r.avgPowerWatts || 0),
          borderColor: '#38bdf8',
          backgroundColor: 'rgba(56, 189, 248, 0.22)',
          fill: true,
          tension: 0.3,
          yAxisID: 'y'
        },
        {
          label: this.i18n.t('STATS_CHART_SPEED_KMH'),
          data: rows.map((r) => r.avgSpeedKmh || 0),
          borderColor: '#22c55e',
          backgroundColor: 'rgba(34, 197, 94, 0.2)',
          tension: 0.3,
          yAxisID: 'y1'
        }
      ];
      scales = {
        x: scales.x,
        y: { position: 'left', ticks: { color: '#38bdf8' }, grid: { color: 'rgba(148,163,184,0.12)' } },
        y1: { position: 'right', ticks: { color: '#4ade80' }, grid: { drawOnChartArea: false } }
      };
    } else {
      datasets = [
        {
          label: this.i18n.t('STATS_CHART_HR_BPM'),
          data: rows.map((r) => r.avgHeartRateBpm || 0),
          borderColor: '#ef4444',
          backgroundColor: 'rgba(239, 68, 68, 0.2)',
          tension: 0.3,
          yAxisID: 'y'
        },
        {
          label: this.i18n.t('STATS_CHART_CADENCE_SPM'),
          data: rows.map((r) => r.avgStrokeRate || 0),
          borderColor: '#eab308',
          backgroundColor: 'rgba(234, 179, 8, 0.2)',
          tension: 0.3,
          yAxisID: 'y1'
        }
      ];
      scales = {
        x: scales.x,
        y: { position: 'left', ticks: { color: '#f87171' }, grid: { color: 'rgba(148,163,184,0.12)' } },
        y1: { position: 'right', ticks: { color: '#facc15' }, grid: { drawOnChartArea: false } }
      };
    }

    this.charts.push(
      new Chart(canvas, {
        type: 'bar',
        data: { labels, datasets },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          interaction: { mode: 'index', intersect: false },
          plugins: {
            legend: { labels: { color: '#e2e8f0' } }
          },
          scales
        }
      })
    );
  }

  private renderLastRaceCharts(data: any): void {
    const samples: any[] = data?.lastRace?.samples || [];
    if (!samples.length) return;

    const labels = samples.map((s) => `${this.formatTime(s.t)} (${s.d}m)`);

    const c1 = this.lastRacePowerHrCanvas?.nativeElement;
    if (c1) {
      this.charts.push(
        new Chart(c1, {
          type: 'line',
          data: {
            labels,
            datasets: [
              {
                label: this.i18n.t('STATS_CHART_POWER_W'),
                data: samples.map((s) => s.p),
                borderColor: '#38bdf8',
                backgroundColor: 'rgba(56, 189, 248, 0.16)',
                fill: true,
                pointRadius: 0,
                tension: 0.25,
                yAxisID: 'y'
              },
              {
                label: this.i18n.t('STATS_CHART_HR_BPM'),
                data: samples.map((s) => s.hr || null),
                borderColor: '#ef4444',
                pointRadius: 0,
                tension: 0.25,
                yAxisID: 'y1'
              }
            ]
          },
          options: {
            responsive: true,
            maintainAspectRatio: false,
            interaction: { mode: 'index', intersect: false },
            plugins: { legend: { labels: { color: '#e2e8f0' } } },
            scales: {
              x: { ticks: { color: '#94a3b8', maxTicksLimit: 8 }, grid: { color: 'rgba(148,163,184,0.08)' } },
              y: { position: 'left', ticks: { color: '#38bdf8' }, grid: { color: 'rgba(148,163,184,0.12)' } },
              y1: { position: 'right', ticks: { color: '#f87171' }, grid: { drawOnChartArea: false } }
            }
          }
        })
      );
    }

    const c2 = this.lastRaceSpeedPaceCanvas?.nativeElement;
    if (c2) {
      this.charts.push(
        new Chart(c2, {
          type: 'line',
          data: {
            labels,
            datasets: [
              {
                label: this.i18n.t('STATS_CHART_SPEED_KMH'),
                data: samples.map((s) => s.v),
                borderColor: '#22c55e',
                backgroundColor: 'rgba(34, 197, 94, 0.14)',
                fill: true,
                pointRadius: 0,
                tension: 0.25,
                yAxisID: 'y'
              },
              {
                label: this.i18n.t('STATS_CHART_PACE_500M'),
                data: samples.map((s) => s.pace || null),
                borderColor: '#facc15',
                pointRadius: 0,
                tension: 0.25,
                yAxisID: 'y1'
              }
            ]
          },
          options: {
            responsive: true,
            maintainAspectRatio: false,
            interaction: { mode: 'index', intersect: false },
            plugins: {
              legend: { labels: { color: '#e2e8f0' } },
              tooltip: {
                callbacks: {
                  label: (ctx) => {
                    if (ctx.datasetIndex === 1 && ctx.parsed.y) {
                      return `${ctx.dataset.label}: ${this.formatPace(ctx.parsed.y)} /500m`;
                    }
                    return `${ctx.dataset.label}: ${ctx.parsed.y}`;
                  }
                }
              }
            },
            scales: {
              x: { ticks: { color: '#94a3b8', maxTicksLimit: 8 }, grid: { color: 'rgba(148,163,184,0.08)' } },
              y: { position: 'left', ticks: { color: '#4ade80' }, grid: { color: 'rgba(148,163,184,0.12)' } },
              y1: {
                position: 'right',
                reverse: true,
                ticks: {
                  color: '#facc15',
                  callback: (val) => this.formatPace(val)
                },
                grid: { drawOnChartArea: false }
              }
            }
          }
        })
      );
    }

    const c3 = this.lastRaceEnergyWorkCanvas?.nativeElement;
    if (c3) {
      this.charts.push(
        new Chart(c3, {
          type: 'line',
          data: {
            labels,
            datasets: [
              {
                label: this.i18n.t('STATS_CHART_CALORIES'),
                data: samples.map((s) => s.kcal),
                borderColor: '#f97316',
                backgroundColor: 'rgba(249, 115, 22, 0.16)',
                fill: true,
                pointRadius: 0,
                tension: 0.25
              },
              {
                label: this.i18n.t('STATS_CHART_WORK_KJ'),
                data: samples.map((s) => s.kj),
                borderColor: '#a855f7',
                backgroundColor: 'rgba(168, 85, 247, 0.16)',
                fill: true,
                pointRadius: 0,
                tension: 0.25
              }
            ]
          },
          options: {
            responsive: true,
            maintainAspectRatio: false,
            interaction: { mode: 'index', intersect: false },
            plugins: { legend: { labels: { color: '#e2e8f0' } } },
            scales: {
              x: { ticks: { color: '#94a3b8', maxTicksLimit: 8 }, grid: { color: 'rgba(148,163,184,0.08)' } },
              y: { ticks: { color: '#cbd5e1' }, grid: { color: 'rgba(148,163,184,0.12)' } }
            }
          }
        })
      );
    }
  }

  private renderCategoryChart(data: any): void {
    const canvas = this.categoryCompareCanvas?.nativeElement;
    const cmp = data?.categoryComparison;
    if (!canvas || !cmp) return;

    this.charts.push(
      new Chart(canvas, {
        type: 'bar',
        data: {
          labels: [
            this.i18n.t('STATS_CHART_POWER_W'),
            this.i18n.t('STATS_CHART_SPEED_KMH'),
            this.i18n.t('STATS_CHART_CADENCE_SPM'),
            this.i18n.t('STATS_CHART_CALORIES'),
            this.i18n.t('STATS_CHART_WORK_KJ')
          ],
          datasets: [
            {
              label: this.i18n.t('STATS_CAT_YOU'),
              data: [
                cmp.userMetrics.avgPowerWatts,
                cmp.userMetrics.avgSpeedKmh,
                cmp.userMetrics.avgStrokeRate,
                cmp.userMetrics.avgCaloriesPerRace,
                cmp.userMetrics.avgWorkKjPerRace
              ],
              backgroundColor: 'rgba(56, 189, 248, 0.8)'
            },
            {
              label: this.i18n.t('STATS_CAT_AVG'),
              data: [
                cmp.categoryAvg.avgPowerWatts,
                cmp.categoryAvg.avgSpeedKmh,
                cmp.categoryAvg.avgStrokeRate,
                cmp.categoryAvg.avgCaloriesPerRace,
                cmp.categoryAvg.avgWorkKjPerRace
              ],
              backgroundColor: 'rgba(148, 163, 184, 0.55)'
            },
            {
              label: this.i18n.t('STATS_CAT_TOP10'),
              data: [
                cmp.categoryTop10.avgPowerWatts,
                cmp.categoryTop10.avgSpeedKmh,
                cmp.categoryAvg.avgStrokeRate,
                cmp.categoryAvg.avgCaloriesPerRace,
                cmp.categoryAvg.avgWorkKjPerRace
              ],
              backgroundColor: 'rgba(250, 204, 21, 0.65)'
            }
          ]
        },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          plugins: { legend: { labels: { color: '#e2e8f0' } } },
          scales: {
            x: { ticks: { color: '#cbd5e1' }, grid: { color: 'rgba(148,163,184,0.08)' } },
            y: { ticks: { color: '#cbd5e1' }, grid: { color: 'rgba(148,163,184,0.12)' } }
          }
        }
      })
    );
  }

  getActivityPoints(act: any): number {
    if (!act || act.isSimulated || act.is_simulated) return 0;
    const raw = act.pointsEarned ?? act.points;
    const n = Number(raw);
    return Number.isFinite(n) && n > 0 ? Math.round(n) : 0;
  }

  formatActivityPoints(act: any): string {
    if (act?.isSimulated || act?.is_simulated) return 'TEST (0 pt)';
    const pts = this.getActivityPoints(act);
    return pts > 0 ? `+${pts} pts` : '—';
  }

  formatPace(val?: any): string {
    if (val === null || val === undefined || val === '') return '--:--';
    if (typeof val === 'string') {
      const trimmed = val.trim();
      if (!trimmed || trimmed === '--:--' || trimmed === '-' || trimmed === 'NaN:NaN' || trimmed === 'NaN') return '--:--';
      if (trimmed.includes(':') || trimmed.includes("'")) return trimmed;
      val = Number(trimmed);
    }
    const sec = Number(val);
    if (!Number.isFinite(sec) || sec <= 0) return '--:--';
    const mins = Math.floor(sec / 60);
    const secs = Math.floor(sec % 60);
    return `${mins}:${secs < 10 ? '0' : ''}${secs}`;
  }

  formatTime(val?: any): string {
    if (val === null || val === undefined || val === '') return '00:00';
    if (typeof val === 'string') {
      const trimmed = val.trim();
      if (!trimmed || trimmed === 'NaN' || trimmed === '--') return '00:00';
      if (trimmed.includes(':')) return trimmed;
      val = Number(trimmed);
    }
    const sec = Number(val);
    if (!Number.isFinite(sec) || sec <= 0) return '00:00';
    const mins = Math.floor(sec / 60);
    const secs = Math.floor(sec % 60);
    return `${mins}:${secs < 10 ? '0' : ''}${secs}`;
  }
}
