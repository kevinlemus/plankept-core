from fpdf import FPDF
from pathlib import Path
pdf = FPDF()
pdf.set_auto_page_break(False)
for i in range(3):
    pdf.add_page()
    pdf.set_font('Arial', size=24)
    pdf.cell(0, 10, txt=f'Page {i+1}', ln=1, align='C')
out = Path('test.pdf')
pdf.output(str(out))
print('created', out.absolute())
