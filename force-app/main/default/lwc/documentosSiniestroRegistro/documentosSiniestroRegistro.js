// documentosSiniestroRegistro/documentosSiniestroRegistro.js
// Documentos en la ficha del siniestro (en lugar de «Archivos Adjuntos» y «Cartas de Autorización»): sus archivos (del
// siniestro, de sus solicitudes y de su lista de documentos) con su tipo, y cuáles son carta de autorización (se
// adjuntan a los avisos al cliente; se marcan o desmarcan aquí). Para agregar documentos usa c-documentos-siniestro:
// se sueltan, la IA los lee y se proponen los datos que cambian (del siniestro y de la solicitud elegida, y el pago si
// trae finiquito); el ejecutivo elige cuáles se aplican. Al guardar, los archivos se adjuntan al siniestro, a la
// solicitud y a un documento de su tipo, y una factura repetida (por su folio fiscal) no se deja guardar.
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { getPicklistValuesByRecordType } from 'lightning/uiObjectInfoApi';
import CLAIM from '@salesforce/schema/Claim';
import { fold } from 'c/lectorArchivos';
import documentosDeSiniestro from '@salesforce/apex/SiniestroDocumentos.documentosDeSiniestro';
import marcarCarta from '@salesforce/apex/SiniestroDocumentos.marcarCarta';
import actualizarSiniestro from '@salesforce/apex/SiniestroDocumentos.actualizarSiniestro';
import adjuntarArchivo from '@salesforce/apex/SiniestroDocumentos.adjuntarArchivo';
import registrarPago from '@salesforce/apex/SiniestrosController.registrarPago';

// Archivos que se adjuntan desde aquí (los más pesados se suben con el cargador de abajo).
const MAX_ADJUNTO = 3 * 1024 * 1024;
const FECHA_ISO = /^\d{4}-\d{2}-\d{2}$/;
const leerBase64 = (file) => new Promise((ok, mal) => {
    const r = new FileReader();
    r.onload = () => ok(String(r.result).split(',')[1] || '');
    r.onerror = () => mal(r.error);
    r.readAsDataURL(file);
});
const numeroONulo = (v) => (v === null || v === undefined || v === '' || isNaN(Number(v)) ? null : Number(v));
const fechaTxt = (d) => (d ? String(d).slice(0, 10).split('-').reverse().join('/') : '');
const moneda = (n) => Number(n).toLocaleString('es-MX', { style: 'currency', currency: 'MXN' });
const clabeValida = (c) => {
    if (!/^[0-9]{18}$/.test(c || '')) { return false; }
    let suma = 0;
    for (let i = 0; i < 17; i++) { suma += (Number(c[i]) * [3, 7, 1][i % 3]) % 10; }
    return (10 - (suma % 10)) % 10 === Number(c[17]);
};
const ETIQUETA = /^(n[º°o]|no|num|n[uú]mero|de|del|siniestro|claim|folio|referencia|tr[aá]mite|[-:#])$/i;
const sinEtiqueta = (v) => {
    const partes = String(v || '').trim().split(/\s+/);
    while (partes.length > 1 && ETIQUETA.test(partes[0].replace(/[.:]$/, ''))) { partes.shift(); }
    return partes.join(' ');
};
const SOLO_SINIESTRO = 'siniestro';

export default class DocumentosSiniestroRegistro extends NavigationMixin(LightningElement) {
    @api recordId;

    familia = 'personas';
    recordTypeId;
    picklists = {};
    siniestro = null;
    solicitudes = [];
    archivos = [];
    solicitudId = SOLO_SINIESTRO;
    propuestas = [];
    pago = null;
    cargando = false;
    guardando = false;
    error = '';
    porSubir = [];

    connectedCallback() { this.cargar(); }

    @wire(getPicklistValuesByRecordType, { objectApiName: CLAIM, recordTypeId: '$recordTypeId' })
    cargarPicklists({ data }) {
        if (!data) { return; }
        const op = (f) => ((data.picklistFieldValues[f] || {}).values || []).map((v) => ({ label: v.label, value: v.value }));
        this.picklists = { tipo: op('LossType'), causa: op('ClaimReasonType') };
    }

    async cargar() {
        if (!this.recordId) { return; }
        this.cargando = true;
        try {
            const r = await documentosDeSiniestro({ claimId: this.recordId });
            this.familia = r.familia;
            this.recordTypeId = r.recordTypeId;
            this.siniestro = r.siniestro;
            this.solicitudes = r.solicitudes || [];
            this.archivos = (r.archivos || []).map((a) => ({
                ...a, nombre: a.extension ? `${a.titulo}.${a.extension}` : a.titulo, fechaTxt: fechaTxt(a.fecha),
                tipoTxt: a.tipo || (a.uuid ? 'Factura' : '—')
            }));
            // Por omisión, la última solicitud de pago (la del trámite en curso).
            if (this.solicitudId === SOLO_SINIESTRO || !this.solicitudes.some((s) => s.id === this.solicitudId)) {
                this.solicitudId = this.solicitudes.length ? this.solicitudes[this.solicitudes.length - 1].id : SOLO_SINIESTRO;
            }
        } catch (e) {
            this.error = this.mensaje(e);
        } finally {
            this.cargando = false;
        }
    }

    // ===== Archivos del siniestro =====
    get hayArchivos() { return this.archivos.length > 0; }
    get totalArchivos() { return `${this.archivos.length} archivo(s); ${this.archivos.filter((a) => a.carta).length} carta(s) de autorización`; }
    handleVer(e) {
        this[NavigationMixin.Navigate]({ type: 'standard__namedPage', attributes: { pageName: 'filePreview' },
            state: { selectedRecordId: e.currentTarget.dataset.id } });
    }
    async handleCarta(e) {
        const id = e.target.dataset.id;
        const carta = e.target.checked;
        try {
            await marcarCarta({ contentDocumentId: id, carta });
            this.archivos = this.archivos.map((a) => (a.id === id ? { ...a, carta } : a));
        } catch (err) {
            e.target.checked = !carta;
            this.toast('Carta de autorización', this.mensaje(err), 'error');
        }
    }

    // ===== Solicitud a la que se adjunta =====
    get haySolicitudes() { return this.solicitudes.length > 0; }
    get opcionesSolicitud() {
        return this.solicitudes.map((s) => ({ label: `${s.nombre} · ${s.estatus}${s.referencia ? ` · ${s.referencia}` : ''}`, value: s.id }))
            .concat([{ label: 'Solo al siniestro (sin solicitud)', value: SOLO_SINIESTRO }]);
    }
    get solicitud() { return this.solicitudes.find((s) => s.id === this.solicitudId) || null; }
    handleSolicitud(e) {
        this.solicitudId = e.detail.value;
        // Las propuestas de la solicitud dependen de cuál se eligió.
        if (this._leidos) { this.proponer(this._leidos); }
    }

    // ===== Lo que trae cada documento =====
    handleLeidos(e) {
        this._leidos = e.detail || {};
        this.proponer(this._leidos);
    }
    // Datos que cambian: del siniestro y de la solicitud elegida (marcados si hoy están vacíos) y el pago del finiquito.
    proponer({ datos, clabeTexto }) {
        const d = datos || {};
        const s = this.siniestro || {};
        const personas = this.familia === 'personas';
        const lista = [];
        const agregar = (clave, etiqueta, actual, nuevo, mostrar) => {
            if (nuevo === null || nuevo === undefined || nuevo === '') { return; }
            if (fold(actual) === fold(nuevo)) { return; }
            lista.push({ clave, etiqueta, actual: actual ? (mostrar ? mostrar(actual) : actual) : '—', nuevo: mostrar ? mostrar(nuevo) : nuevo,
                valor: nuevo, marcado: !actual });
        };
        agregar('tipo', 'Tipo de siniestro', s.tipo, this.valorDe(this.picklists.tipo, d.tipo));
        agregar('causa', 'Causa', s.causa, this.valorDe(this.picklists.causa, d.causa));
        agregar('fecha', 'Fecha del siniestro', s.fecha, FECHA_ISO.test(d.fechaSiniestro || '') ? d.fechaSiniestro : null, fechaTxt);
        if (personas) {
            agregar('fechaAtencion', 'Fecha de atención', s.fechaAtencion, FECHA_ISO.test(d.fechaAtencion || '') ? d.fechaAtencion : null, fechaTxt);
            agregar('hospital', 'Hospital', s.hospital, d.hospital);
        } else {
            agregar('lugar', 'Lugar del siniestro', s.lugar, d.lugar ? String(d.lugar).slice(0, 255) : null);
        }
        agregar('diagnostico', personas ? 'Diagnóstico' : 'Descripción del daño', s.diagnostico, d.diagnostico ? String(d.diagnostico).slice(0, 255) : null);
        agregar('numeroSiniestro', 'Número de siniestro de la aseguradora', s.numeroSiniestro, d.numeroSiniestro ? sinEtiqueta(d.numeroSiniestro).slice(0, 255) : null);
        agregar('observaciones', 'Observaciones', s.observaciones, d.observaciones);
        const sol = this.solicitud;
        if (sol) {
            const clabeDocs = d.clabe ? String(d.clabe).replace(/[^0-9]/g, '') : '';
            const clabe = clabeValida(clabeTexto) ? clabeTexto : (clabeValida(clabeDocs) ? clabeDocs : null);
            agregar('referencia', `Referencia de ${sol.nombre}`, sol.referencia, d.referencia ? sinEtiqueta(d.referencia).slice(0, 255) : null);
            agregar('clabe', `CLABE de ${sol.nombre}`, sol.clabe, clabe);
            agregar('fechaRecepcion', `Fecha de recepción de ${sol.nombre}`, sol.recibida ? String(sol.recibida).slice(0, 10) : null,
                FECHA_ISO.test(d.fechaRecepcion || '') ? d.fechaRecepcion : null, fechaTxt);
        }
        this.propuestas = lista;
        // Finiquito: el pago de la solicitud elegida, si aún no está pagada.
        const fin = d.pago && numeroONulo(d.pago.pagado) > 0 ? d.pago : null;
        this.pago = fin && sol && sol.estatus !== 'Pagado' ? {
            marcado: true, monto: numeroONulo(fin.pagado), fecha: FECHA_ISO.test(fin.fecha || '') ? fin.fecha : null,
            identificador: fin.folio ? sinEtiqueta(fin.folio).slice(0, 255) : (d.referencia ? sinEtiqueta(d.referencia).slice(0, 255) : null),
            noCubierto: numeroONulo(fin.noCubierto), deducible: numeroONulo(fin.deducible), coaseguro: numeroONulo(fin.coaseguro)
        } : null;
    }
    valorDe(opciones, texto) {
        if (!texto) { return null; }
        const o = (opciones || []).find((x) => fold(x.value) === fold(texto) || fold(x.label) === fold(texto));
        return o ? o.value : null;
    }
    get hayPropuestas() { return this.propuestas.length > 0 || !!this.pago; }
    get textoPago() {
        const p = this.pago;
        if (!p) { return ''; }
        const partes = [`${moneda(p.monto)}${p.fecha ? ` el ${fechaTxt(p.fecha)}` : ''}`];
        if (p.noCubierto) { partes.push(`no cubierto ${moneda(p.noCubierto)}`); }
        if (p.deducible) { partes.push(`deducible ${moneda(p.deducible)}`); }
        if (p.coaseguro) { partes.push(`coaseguro ${moneda(p.coaseguro)}`); }
        return `Registrar el pago del finiquito a ${this.solicitud ? this.solicitud.nombre : 'la solicitud'}: ${partes.join(', ')}.`;
    }
    handlePropuesta(e) {
        const clave = e.target.dataset.clave;
        this.propuestas = this.propuestas.map((p) => (p.clave === clave ? { ...p, marcado: e.target.checked } : p));
    }
    handlePago(e) { this.pago = { ...this.pago, marcado: e.target.checked }; }

    // ===== Guardar =====
    async guardar() {
        this.error = '';
        this.porSubir = [];
        const docs = this.template.querySelector('c-documentos-siniestro');
        const claimId = this.recordId;
        const solicitudId = this.solicitudId === SOLO_SINIESTRO ? null : this.solicitudId;
        this.guardando = true;
        try {
            // Una factura no se reclama dos veces.
            const repetidas = docs ? await docs.revisarFacturas() : [];
            if (repetidas.length) {
                this.error = `No se guardó: ${repetidas.join('; ')}. Quita esas facturas.`;
                return;
            }
            const cambios = {};
            this.propuestas.filter((p) => p.marcado).forEach((p) => { cambios[p.clave] = p.valor; });
            const hayCambios = Object.keys(cambios).length > 0;
            if (hayCambios) { await actualizarSiniestro({ claimId, solicitudId, cambiosJson: JSON.stringify(cambios) }); }
            let adjuntados = 0;
            for (const a of (docs ? docs.archivosParaAdjuntar() : [])) {
                if (a.tamano > MAX_ADJUNTO) { this.porSubir.push(a.nombre); continue; }
                try {
                    // eslint-disable-next-line no-await-in-loop
                    const base64 = await leerBase64(a.file);
                    // eslint-disable-next-line no-await-in-loop
                    await adjuntarArchivo({ claimId, solicitudId, nombre: a.nombre, base64, tipoDocumentoId: a.tipoDocumentoId || null,
                        uuidFactura: a.uuid || null });
                    adjuntados++;
                } catch (e) {
                    this.porSubir.push(a.nombre);
                }
            }
            const pagado = this.pago && this.pago.marcado && solicitudId;
            if (pagado) {
                const p = this.pago;
                await registrarPago({ claimId, datosJson: JSON.stringify({ solicitudId, monto: p.monto, fecha: p.fecha, identificador: p.identificador,
                    noCubierto: p.noCubierto, deducible: p.deducible, coaseguro: p.coaseguro }) });
            }
            const partes = [];
            if (adjuntados) { partes.push(`${adjuntados} documento(s) adjuntado(s)`); }
            if (hayCambios) { partes.push(`${Object.keys(cambios).length} dato(s) actualizado(s)`); }
            if (pagado) { partes.push('pago registrado'); }
            this.toast('Documentos', partes.length ? `${partes.join(', ')}.` : 'No había nada que guardar.', 'success');
            if (docs) { docs.limpiar(); }
            this.propuestas = [];
            this.pago = null;
            this._leidos = null;
            notifyRecordUpdateAvailable([{ recordId: claimId }]);
            await this.cargar();
        } catch (e) {
            this.error = this.mensaje(e);
        } finally {
            this.guardando = false;
        }
    }
    get hayPorSubir() { return this.porSubir.length > 0; }
    get textoPorSubir() { return `Súbelos aquí: ${this.porSubir.join(', ')} (pesan más de 3 MB o no se pudieron adjuntar).`; }
    async handleSubidos() {
        this.porSubir = [];
        await this.cargar();
    }

    toast(title, message, variant) { this.dispatchEvent(new ShowToastEvent({ title, message, variant })); }
    mensaje(e) { return (e && e.body && e.body.message) || (e && e.message) || 'Ocurrió un error.'; }
}
