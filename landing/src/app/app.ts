import { Component, AfterViewInit } from '@angular/core';
import { CommonModule } from '@angular/common';

const routes = [];

@Component({
  selector: 'app-root',
  standalone: true,
  imports: [CommonModule],
  templateUrl: './app.html',
  styleUrls: ['./app.css']
})
export class App implements AfterViewInit {
  // the landing app serves files from the `public` directory at the site root,
  // so the local installer download lives at the site root.
  downloadUrl = '/PlanKept-1.0.2.msi';
  gumroadUrl = 'https://gumroad.com/l/your-product';
  showDownloadDialog = false;
  showDownloadHint = false;

  openDownloadDialog() {
    this.showDownloadDialog = true;
  }

  closeDownloadDialog() {
    this.showDownloadDialog = false;
  }

  beginDownload() {
    this.showDownloadDialog = false;
    this.showDownloadHint = true;
  }

  ngAfterViewInit() {
    const sections = document.querySelectorAll('section');
    const obs = new IntersectionObserver(entries => {
      entries.forEach(e => {
        if (e.isIntersecting) {
          e.target.classList.add('visible');
          obs.unobserve(e.target);
        }
      });
    }, { threshold: 0.1 });
    sections.forEach(s => obs.observe(s));
  }
}
