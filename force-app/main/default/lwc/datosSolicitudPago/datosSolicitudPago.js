// datosSolicitudPago/datosSolicitudPago.js
// Datos de una solicitud de pago de un siniestro (PaymentRequest: el folio de un reembolso, inicial o complementario):
// fecha en que se recibió, monto reclamado, documentación entregada, proveedor y número de referencia. Lo usan
// c-nuevo-siniestro (primera solicitud) y c-siniestro-solicitud (reembolso complementario).
// La documentación entregada queda en la lista de documentos de FSC del siniestro (un documento por tipo de
// documento); solo la registra quien tiene la licencia Document Checklist.
import { LightningElement, api, wire } from 'lwc';
import tiposDocumento from '@salesforce/apex/SiniestrosController.tiposDocumento';

// CLABE válida: 18 dígitos y su dígito de control (pesos 3, 7 y 1), como la revisa SiniestrosController.clabeValida.
function clabeValida(c) {
    if (!/^[0-9]{18}$/.test(c || '')) { return false; }
    const pesos = [3, 7, 1];
    let suma = 0;
    for (let i = 0; i < 17; i++) { suma += (Number(c[i]) * pesos[i % 3]) % 10; }
    return (10 - (suma % 10)) % 10 === Number(c[17]);
}

// Fecha de hoy en la hora local (toISOString daría la de UTC: de noche, el día siguiente).
const hoy = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };

export default class DatosSolicitudPago extends LightningElement {
    fechaRecepcion = hoy();
    monto = null;
    documentos = [];
    proveedorId = null;
    referencia = '';
    clabe = '';
    opcionesDocumentacion = [];
    puedeDocumentos = false;
    tiposCargados = false;
    _inicial = null;
    _fechaEditada = false;

    @wire(tiposDocumento)
    tipos({ data, error }) {
        if (data) {
            this.puedeDocumentos = data.puede === true;
            this.opcionesDocumentacion = (data.tipos || []).map((t) => ({ label: t.label, value: t.value }));
            this.tiposCargados = true;
        } else if (error) {
            this.puedeDocumentos = false;
            this.opcionesDocumentacion = [];
            this.tiposCargados = true;
        }
    }

    get sinLicencia() { return this.tiposCargados && !this.puedeDocumentos; }

    // Datos que se encontraron en los documentos del siniestro: llenan lo vacío y suman la documentación.
    @api
    get inicial() { return this._inicial; }
    set inicial(v) {
        this._inicial = v;
        if (!v) { return; }
        if ((this.monto === null || this.monto === '') && v.monto) { this.monto = v.monto; }
        // La fecha de recepción del trámite, si no la cambiaron a mano (empieza con la de hoy).
        if (v.fechaRecepcion && !this._fechaEditada) { this.fechaRecepcion = v.fechaRecepcion; }
        if (!this.referencia && v.referencia) { this.referencia = v.referencia; }
        if (!this.clabe && v.clabe) { this.clabe = String(v.clabe).replace(/[^0-9]/g, ''); }
        if (v.documentos && v.documentos.length) { this.documentos = [...new Set([...(this.documentos || []), ...v.documentos])]; }
    }

    handleCampo(e) {
        const campo = e.target.dataset.campo;
        this[campo] = e.detail.value;
        if (campo === 'fechaRecepcion') { this._fechaEditada = true; }
    }
    handleProveedor(e) { this.proveedorId = e.detail.recordId || null; }
    // CLABE: solo dígitos; con 18, se revisa su dígito de control.
    handleClabe(e) {
        this.clabe = String(e.detail.value || '').replace(/[^0-9]/g, '');
        const input = e.target;
        input.setCustomValidity(this.clabe.length === 18 && !clabeValida(this.clabe) ? 'El dígito de control no coincide: revisa la CLABE.' : '');
    }

    // Valida los campos y regresa los datos (null si falta algo).
    @api
    valores() {
        const campoClabe = this.template.querySelector('lightning-input.clabe');
        if (campoClabe) {
            campoClabe.setCustomValidity(this.clabe && this.clabe.length === 18 && !clabeValida(this.clabe)
                ? 'El dígito de control no coincide: revisa la CLABE.' : '');
        }
        const campos = [...this.template.querySelectorAll('lightning-input')];
        const ok = campos.reduce((v, c) => c.reportValidity() && v, true);
        if (!ok) { return null; }
        return {
            fechaRecepcion: this.fechaRecepcion || null,
            monto: this.monto === null || this.monto === '' ? null : Number(this.monto),
            documentos: this.puedeDocumentos ? [...(this.documentos || [])] : [],
            proveedorId: this.proveedorId,
            referencia: this.referencia || null,
            clabe: this.clabe || null
        };
    }
}
