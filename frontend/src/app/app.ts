import { Component, OnDestroy, OnInit } from '@angular/core';
import { CommonModule } from '@angular/common';
import { Title } from '@angular/platform-browser';

const routes = [];

@Component({
  selector: 'app-root',
  standalone: true,
  imports: [CommonModule],
  templateUrl: './app.html',
  styleUrls: ['./app.css']
})
export class App {
  hover = false;
  progress = 0;
  state: 'idle'|'uploading'|'processing'|'done' = 'idle';
  statusText = '';
  trialMode = true;
  private readonly sessionStorageKey = 'plankept-session-id';
  private readonly sessionId = this.getOrCreateSessionId();
  private heartbeatHandle?: number;
  private readonly beforeUnloadHandler = () => {
    const sessionData = new URLSearchParams({ sessionId: this.sessionId });
    navigator.sendBeacon('/session/close', sessionData);
  };

  constructor(private title: Title) {
    this.title.setTitle('PlanKept');
  }

  ngOnInit() {
    window.addEventListener('beforeunload', this.beforeUnloadHandler);
    void this.postSession('/session/open');
    this.heartbeatHandle = window.setInterval(() => {
      void this.postSession('/session/ping');
    }, 5000);
  }

  ngOnDestroy() {
    if (this.heartbeatHandle !== undefined) {
      window.clearInterval(this.heartbeatHandle);
    }
    window.removeEventListener('beforeunload', this.beforeUnloadHandler);
    void this.postSession('/session/close', true);
  }

  private getOrCreateSessionId() {
    const existing = window.sessionStorage.getItem(this.sessionStorageKey);
    if (existing) {
      return existing;
    }

    const sessionId = typeof crypto !== 'undefined' && 'randomUUID' in crypto
      ? crypto.randomUUID()
      : `${Date.now()}-${Math.random().toString(16).slice(2)}`;

    window.sessionStorage.setItem(this.sessionStorageKey, sessionId);
    return sessionId;
  }

  private async postSession(endpoint: string, keepalive = false) {
    try {
      await fetch(`${endpoint}?sessionId=${encodeURIComponent(this.sessionId)}`, {
        method: 'POST',
        keepalive
      });
    } catch {
      // Ignore transient shutdown races.
    }
  }

  onDragOver(event: DragEvent) {
    event.preventDefault();
    this.hover = true;
  }

  onDragLeave(event: DragEvent) {
    event.preventDefault();
    this.hover = false;
  }

  async onDrop(event: DragEvent) {
    event.preventDefault();
    this.hover = false;
    const files = event.dataTransfer?.files;
    if (!files || files.length === 0) {
      return;
    }
    const file = files[0];
    if (file.type !== 'application/pdf') {
      alert('Please drop a PDF file');
      return;
    }
    this.state = 'uploading';
    this.statusText = 'Uploading...';
    await this.uploadFile(file);
  }

  async uploadFile(file: File) {
    const form = new FormData();
    form.append('file', file, file.name);
    form.append('watermark', this.trialMode ? 'true' : 'false');
    const xhr = new XMLHttpRequest();
    xhr.open('POST', '/convert');

    // upload progress
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable) {
        this.progress = Math.round((e.loaded / e.total) * 100);
        this.statusText = `Uploading... ${this.progress}%`;
      }
    };

    // download/progress messages from server
    let lastLength = 0;
    let totalPages = 0;
    xhr.onprogress = () => {
      const text = xhr.responseText || '';
      if (text.length > lastLength) {
        const newPart = text.substring(lastLength);
        lastLength = text.length;
        const lines = newPart.split(/\r?\n/).map(l=>l.trim()).filter(l=>l);
        for (const line of lines) {
          if (line.startsWith('START')) {
            const parts = line.split(' ');
            totalPages = parseInt(parts[1], 10) || 0;
            this.progress = 0;
          } else if (line.startsWith('PAGE')) {
            const parts = line.split(' ');
            const page = parseInt(parts[1], 10) || 0;
            if (totalPages) {
              this.progress = Math.round((page/totalPages)*100);
              const padded = String(page).padStart(3,'0');
              this.statusText = `Processing page ${padded} of ${totalPages}`;
            }
          }
        }
      }
    };

    xhr.onload = () => {
        if (xhr.status === 200) {
            this.state = 'done';
            this.statusText = 'Done. Your folder is ready.';
            this.progress = 100;
        } else {
            alert('Upload failed');
            this.state = 'idle';
            this.progress = 0;
            this.statusText = '';
        }
    };
    xhr.onerror = () => {
        alert('Network error');
        this.state = 'idle';
        this.progress = 0;
        this.statusText = '';
    };
    xhr.send(form);
  }

  openFolder() {
    // request backend to open the most recent output directory
    fetch('/open').catch(err => console.error('openFolder error', err));
  }

  upgrade() {
    alert('Purchase flow not implemented yet');
  }
}

