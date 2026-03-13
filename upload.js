const fs = require('fs');
const fetch = require('node-fetch');

(async () => {
  const fileStream = fs.createReadStream('sample.pdf');
  const FormData = require('form-data');
  const form = new FormData();
  form.append('file', fileStream, 'sample.pdf');
  form.append('watermark', 'true');
  const res = await fetch('http://localhost:4567/convert', { method: 'POST', body: form });
  console.log('status', res.status);
  const text = await res.text();
  console.log('response:', text);
})();