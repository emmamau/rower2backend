import { Routes } from '@angular/router';
import { appDeepLinkRedirectGuard } from './guards/app-deep-link-redirect.guard';
import { privateRoomGuard } from './guards/private-room.guard';

export const routes: Routes = [
  {
    path: '',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'login',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'reset-password',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'cgu',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'cgu/:lang',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'terms',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'terms/:lang',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'legal',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'legal/:lang',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'conditions-generales-utilisation',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'conditions-generales-utilisation/:lang',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'conditions-generales',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'conditions-generales/:lang',
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'admin',
    loadComponent: () => import('./components/admin-dashboard/admin-dashboard.component').then((m) => m.AdminDashboardComponent)
  },
  {
    path: 'r/:code',
    canActivate: [privateRoomGuard],
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'salon/:code',
    canActivate: [privateRoomGuard],
    loadComponent: () => import('./app').then((m) => m.AppComponent)
  },
  {
    path: 'app',
    children: [
      {
        path: '**',
        canActivate: [appDeepLinkRedirectGuard],
        loadComponent: () => import('./app').then((m) => m.AppComponent)
      }
    ]
  },
  { path: '**', redirectTo: '' }
];
