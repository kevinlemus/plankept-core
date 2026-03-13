import { bootstrapApplication } from '@angular/platform-browser';
import { provideRouter, Routes, withHashLocation } from '@angular/router';
import { App } from './app/app';

const routes: Routes = [];

bootstrapApplication(App, {
  providers: [
    provideRouter(routes, withHashLocation())
  ]
})
  .catch(err => console.error(err));