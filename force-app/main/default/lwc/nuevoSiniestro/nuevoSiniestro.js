// nuevoSiniestro/nuevoSiniestro.js
// Nuevo siniestro (Claim de FSC) en un solo paso: la póliza (o la que se abrió), lo afectado, los datos del siniestro
// (ramo, causa, tipo, fecha y descripción), la cobertura y, si aplica, su primera solicitud de pago; al terminar se
// adjuntan los documentos sin salir de aquí. Lo afectado depende del ramo de la póliza, como sus pestañas:
// - Personas (Asegurados): el asegurado del censo, titular o dependiente; diagnóstico, hospital y fecha de atención.
// - Automóviles (Vehículos) y Daños (Ubicaciones): el bien de la póliza; descripción del daño y lugar del siniestro.
// Reemplaza el botón Nuevo de los siniestros (c:nuevoSiniestroOverride); desde la póliza se abre en una ventana
// (c-siniestro-modal) con la póliza fija y, desde un renglón de Asegurados, Vehículos o Ubicaciones, con lo afectado
// ya elegido: la lista solo trae ese asegurado (y sus dependientes si es titular) o ese bien, sin buscador.
// Documentos (c-documentos-siniestro): lo que entregó el cliente se lee con la IA y llena los campos vacíos (lo
// afectado, si se encuentra en la póliza; tipo, causa, fechas, diagnóstico, hospital o lugar, número de siniestro y la
// solicitud de pago con su monto y su documentación). Al registrar, los archivos de hasta 3 MB se adjuntan al
// siniestro, a su solicitud y al documento de su tipo; los más pesados se suben en la pantalla final.
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';
import { getPicklistValuesByRecordType } from 'lightning/uiObjectInfoApi';
import CLAIM from '@salesforce/schema/Claim';
import buscarPolizas from '@salesforce/apex/SiniestrosController.buscarPolizas';
import datosPoliza from '@salesforce/apex/SiniestrosController.datosPoliza';
import buscarAsegurados from '@salesforce/apex/SiniestrosController.buscarAsegurados';
import buscarBienes from '@salesforce/apex/SiniestrosController.buscarBienes';
import crearSiniestro from '@salesforce/apex/SiniestrosController.crearSiniestro';
import adjuntarArchivo from '@salesforce/apex/SiniestroDocumentos.adjuntarArchivo';
import { fold } from 'c/lectorArchivos';

const ESPERA_BUSQUEDA = 350;
// Archivos que se adjuntan solos al registrar (los más pesados se suben en la pantalla final).
const MAX_ADJUNTO = 3 * 1024 * 1024;
const FECHA_ISO = /^\d{4}-\d{2}-\d{2}$/;
const PAGO_VACIO = { activo: false, monto: null, fecha: null, identificador: '', noCubierto: null, deducible: null, coaseguro: null };
const hoyIso = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const numeroONulo = (v) => (v === null || v === undefined || v === '' || isNaN(Number(v)) ? null : Number(v));
// CLABE válida: 18 dígitos y su dígito de control (pesos 3, 7 y 1).
const clabeValida = (c) => {
    if (!/^[0-9]{18}$/.test(c || '')) { return false; }
    let suma = 0;
    for (let i = 0; i < 17; i++) { suma += (Number(c[i]) * [3, 7, 1][i % 3]) % 10; }
    return (10 - (suma % 10)) % 10 === Number(c[17]);
};
// Número o folio sin la etiqueta que a veces deja la IA («Claim 973087C2013», «Nº Folio: PB01…»).
const ETIQUETA = /^(n[º°o]|no|num|n[uú]mero|de|del|siniestro|claim|folio|referencia|tr[aá]mite|[-:#])$/i;
const sinEtiqueta = (v) => {
    const partes = String(v || '').trim().split(/\s+/);
    while (partes.length > 1 && ETIQUETA.test(partes[0].replace(/[.:]$/, ''))) { partes.shift(); }
    return partes.join(' ');
};
// Número de póliza comparable (sin guiones, espacios ni mayúsculas).
const numeroPoliza = (v) => fold(v).replace(/ /g, '');
// Mismo nombre: comparten al menos dos palabras (o todas, si uno tiene menos de dos).
const mismoNombre = (a, b) => {
    const pa = new Set(fold(a).split(' ').filter((p) => p.length > 2));
    const pb = fold(b).split(' ').filter((p) => p.length > 2);
    const comunes = pb.filter((p) => pa.has(p)).length;
    return comunes >= Math.min(2, pa.size, pb.length);
};
const leerBase64 = (file) => new Promise((ok, mal) => {
    const r = new FileReader();
    r.onload = () => ok(String(r.result).split(',')[1] || '');
    r.onerror = () => mal(r.error);
    r.readAsDataURL(file);
});
const COLUMNAS_ASEGURADOS = [
    { label: 'Asegurado', fieldName: 'nombre' },
    { label: 'Certificado', fieldName: 'certificado', initialWidth: 130 },
    { label: 'Titular o dependiente', fieldName: 'parentesco' },
    { label: 'Estatus', fieldName: 'estatus', initialWidth: 110 }
];
const COLUMNAS_BIENES = {
    autos: [
        { label: 'Vehículo', fieldName: 'nombre' },
        { label: 'Inciso, modelo, serie y placas', fieldName: 'detalle' },
        { label: 'Estatus', fieldName: 'estatus', initialWidth: 110 }
    ],
    danos: [
        { label: 'Ubicación', fieldName: 'nombre' },
        { label: 'Detalle', fieldName: 'detalle' },
        { label: 'Estatus', fieldName: 'estatus', initialWidth: 110 }
    ]
};
const SUBTITULOS = {
    personas: 'Siniestro de personas: Gastos médicos mayores, Vida y Accidentes personales.',
    autos: 'Siniestro de automóviles: el vehículo de la póliza.',
    danos: 'Siniestro de daños: la ubicación de la póliza.'
};
const FORM_VACIO = { ramo: null, causa: null, tipo: null, fecha: null, diagnostico: '', hospital: '', fechaAtencion: null, lugar: '',
    medio: null, numeroAseguradora: '', observaciones: '', coberturaId: '', correo: '' };

const fechaTxt = (d) => (d ? d.split('-').reverse().join('/') : '');

export default class NuevoSiniestro extends NavigationMixin(LightningElement) {
    // Como acción de la póliza llega su Id; como botón Nuevo de los siniestros, nada.
    @api recordId;
    @api objectApiName;
    // En la ventana de la póliza: la póliza fija y, desde un renglón, el asegurado o el bien (o su inciso) ya elegido.
    @api policyId;
    @api participanteId;
    @api bienId;
    @api enModal = false;

    recordTypeId;
    familia = 'personas';
    picklists = {};
    columnasAsegurados = COLUMNAS_ASEGURADOS;

    // Póliza
    textoPoliza = '';
    polizas = [];
    buscandoPolizas = false;
    poliza = null;
    coberturas = [];
    // Lo afectado: asegurado (personas) o bien (vehículo o ubicación)
    texto = '';
    opciones = [];
    buscando = false;
    elegidoId = null;
    preElegido = null;
    // Desde un renglón: solo ese asegurado (y sus dependientes si es titular) o ese bien; sin buscador.
    delRenglon = null;
    // Siniestro
    form = { ...FORM_VACIO };
    // Correo para avisos: se propone el del titular (o el del contratante en un bien) hasta que el ejecutivo lo cambie.
    correoContratante = '';
    correoEditado = false;
    conSolicitud = false;
    // Datos de la solicitud de pago que se encontraron en los documentos (monto, referencia y documentación).
    inicialSolicitud = null;
    avisoDocumentos = '';
    // De quién y de qué póliza son los documentos (para avisar si no coinciden con lo elegido).
    docsLeidos = null;
    // Pago de la aseguradora si la solicitud ya viene pagada (finiquito).
    pago = { ...PAGO_VACIO };
    guardando = false;
    textoGuardando = 'Registrando';
    error = '';
    // Resultado
    creado = null;
    // Documentos al registrar: cuántos se adjuntaron y cuáles hay que subir a mano.
    adjuntados = 0;
    porSubir = [];

    connectedCallback() {
        this.delRenglon = this.participanteId || this.bienId || null;
        this.preElegido = this.delRenglon;
        const fija = this.polizaFija;
        if (fija) { this.elegirPoliza(fija); }
    }

    @wire(getPicklistValuesByRecordType, { objectApiName: CLAIM, recordTypeId: '$recordTypeId' })
    cargarPicklists({ data }) {
        if (!data) { return; }
        const op = (f) => ((data.picklistFieldValues[f] || {}).values || []).map((v) => ({ label: v.label, value: v.value }));
        this.picklists = { ramo: op('ClaimType'), causa: op('ClaimReasonType'), tipo: op('LossType'), medio: op('FnolChannel') };
        // Un ramo con un solo valor (Automóviles, Daños) queda elegido.
        if (!this.form.ramo && this.picklists.ramo.length === 1) { this.form = { ...this.form, ramo: this.picklists.ramo[0].value }; }
    }

    // ===== Póliza =====
    // Póliza que no se cambia: la de la ventana de la póliza o la de la acción de la póliza.
    get polizaFija() {
        if (this.policyId) { return this.policyId; }
        return this.objectApiName === 'InsurancePolicy' && this.recordId ? this.recordId : null;
    }
    handleBuscarPoliza(e) {
        this.textoPoliza = e.target.value || '';
        clearTimeout(this._tPoliza);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._tPoliza = setTimeout(() => this.buscarPolizas(), ESPERA_BUSQUEDA);
    }
    async buscarPolizas() {
        const t = this.textoPoliza.trim();
        if (t.length < 3) { this.polizas = []; return; }
        this.buscandoPolizas = true;
        try {
            const l = await buscarPolizas({ texto: t });
            if (t !== this.textoPoliza.trim()) { return; }
            this.polizas = l.map((p) => ({ ...p, detalle: this.detallePoliza(p) }));
        } catch (e) {
            this.error = this.mensaje(e);
        } finally {
            this.buscandoPolizas = false;
        }
    }
    detallePoliza(p) {
        return [p.contratante, p.aseguradora, p.ramo, p.inicio ? `${fechaTxt(p.inicio)} al ${fechaTxt(p.fin)}` : '', p.estatus]
            .filter((x) => x).join(' · ');
    }
    handleElegirPoliza(e) { this.elegirPoliza(e.currentTarget.dataset.id); }
    async elegirPoliza(id) {
        this.error = '';
        try {
            const r = await datosPoliza({ policyId: id });
            this.poliza = { ...r.poliza, detalle: this.detallePoliza(r.poliza) };
            this.coberturas = r.coberturas || [];
            // Cambiar de familia cambia el tipo de registro y sus listas.
            if (r.familia !== this.familia || r.recordTypeId !== this.recordTypeId) {
                this.picklists = {};
                this.form = { ...this.form, ramo: null, causa: null, tipo: null };
            }
            this.familia = r.familia || 'personas';
            this.recordTypeId = r.recordTypeId;
            this.correoContratante = r.correoContratante || '';
            this.form = { ...this.form, ramo: r.ramo || this.form.ramo, coberturaId: '' };
            this.polizas = [];
            this.elegidoId = null;
            this.texto = '';
            await this.buscar();
            this.ajustarCobertura();
            this.sugerirCorreo();
        } catch (e) {
            this.error = this.mensaje(e);
        }
    }
    cambiarPoliza() {
        this.poliza = null;
        this.opciones = [];
        this.elegidoId = null;
        this.preElegido = null;
        this.delRenglon = null;
    }
    get sinPoliza() { return !this.poliza; }
    get hayPolizas() { return this.polizas.length > 0; }
    get sinResultadosPoliza() { return !this.buscandoPolizas && this.textoPoliza.trim().length >= 3 && !this.polizas.length; }
    get puedeCambiarPoliza() { return !this.polizaFija; }
    get mostrarEncabezado() { return !this.enModal; }
    get subtitulo() { return SUBTITULOS[this.familia] || SUBTITULOS.personas; }

    // ===== Lo afectado =====
    get esPersonas() { return this.familia === 'personas'; }
    get esBien() { return !this.esPersonas; }
    get tituloAfectado() {
        if (this.familia === 'autos') { return 'Vehículo afectado'; }
        if (this.familia === 'danos') { return 'Ubicación afectada'; }
        return 'Asegurado afectado';
    }
    get placeholderAfectado() {
        if (this.familia === 'autos') { return 'Descripción, inciso, serie o placas'; }
        if (this.familia === 'danos') { return 'Nombre o domicilio de la ubicación'; }
        return 'Nombre o certificado';
    }
    get textoSinOpciones() {
        if (this.familia === 'autos') { return 'La póliza no tiene vehículos con esos datos.'; }
        if (this.familia === 'danos') { return 'La póliza no tiene ubicaciones con esos datos.'; }
        return 'La póliza no tiene asegurados con ese nombre o certificado.';
    }
    get ayudaAfectado() {
        if (!this.esPersonas) { return 'El contratante de la póliza queda como reclamante.'; }
        return this.delRenglon
            ? 'El asegurado de su renglón y, si es titular, sus dependientes. Si es dependiente, su titular se agrega como reclamante.'
            : 'Si es dependiente, su titular se agrega como reclamante.';
    }
    get conBuscador() { return !this.delRenglon; }
    get columnas() { return this.esPersonas ? COLUMNAS_ASEGURADOS : (COLUMNAS_BIENES[this.familia] || COLUMNAS_BIENES.danos); }
    handleBuscar(e) {
        this.texto = e.target.value || '';
        clearTimeout(this._tBuscar);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._tBuscar = setTimeout(() => this.buscar(), ESPERA_BUSQUEDA);
    }
    async buscar() {
        if (!this.poliza) { return; }
        const t = this.texto;
        const pre = this.preElegido;
        const desde = this.delRenglon;
        this.buscando = true;
        try {
            const personas = this.esPersonas;
            const l = personas
                ? await buscarAsegurados({ policyId: this.poliza.id, texto: t, elegidoId: desde })
                : await buscarBienes({ policyId: this.poliza.id, texto: t, elegidoId: desde });
            if (t !== this.texto) { return; }
            this.opciones = l.map((a) => ({
                ...a,
                parentesco: personas ? (a.titular ? `Dependiente de ${a.titular}` : 'Titular') : undefined,
                estatus: a.vigente ? 'Vigente' : 'Baja'
            }));
            // Lo que viene elegido desde su renglón queda seleccionado (una sola vez).
            if (pre) {
                const elegido = this.opciones.find((o) => o.id === pre || o.incisoId === pre);
                // Si ya no está en la póliza, llega la lista completa: se vuelve a mostrar el buscador.
                if (elegido) { this.elegidoId = elegido.id; } else { this.delRenglon = null; }
                this.preElegido = null;
                this.sugerirCorreo();
            }
        } catch (e) {
            this.error = this.mensaje(e);
        } finally {
            this.buscando = false;
        }
    }
    handleElegir(e) {
        const sel = e.detail.selectedRows || [];
        this.elegidoId = sel.length ? sel[0].id : null;
        this.ajustarCobertura();
        this.sugerirCorreo();
    }
    sugerirCorreo() {
        if (this.correoEditado) { return; }
        const o = this.opciones.find((x) => x.id === this.elegidoId);
        const correo = this.esPersonas ? (o && o.correoAvisos) || '' : this.correoContratante;
        this.form = { ...this.form, correo };
    }
    get seleccion() { return this.elegidoId ? [this.elegidoId] : []; }
    get sinOpciones() { return !this.buscando && !this.opciones.length; }

    // ===== Siniestro =====
    handleCampo(e) {
        const campo = e.target.dataset.campo;
        const valor = e.detail.value;
        this.form = { ...this.form, [campo]: valor };
        if (campo === 'correo') { this.correoEditado = true; }
        // Un reembolso trae su solicitud de pago; los demás tipos, solo si se pide.
        if (campo === 'tipo' && this.esPersonas) { this.conSolicitud = valor === 'Reembolso'; }
    }
    handleConSolicitud(e) { this.conSolicitud = e.target.checked; }
    // Coberturas de la póliza y, en un bien, también las de ese bien.
    get coberturasDisponibles() {
        return this.coberturas.filter((c) => !c.bienId || (this.esBien && c.bienId === this.elegidoId));
    }
    ajustarCobertura() {
        const l = this.coberturasDisponibles;
        if (this.form.coberturaId && !l.some((c) => c.id === this.form.coberturaId)) { this.form = { ...this.form, coberturaId: '' }; }
        if (!this.form.coberturaId && l.length === 1) { this.form = { ...this.form, coberturaId: l[0].id }; }
    }
    get opcionesCobertura() {
        return [{ label: 'Sin cobertura de la póliza (se usa el tipo de siniestro)', value: '' }]
            .concat(this.coberturasDisponibles.map((c) => ({ label: c.nombre, value: c.id })));
    }
    get etiquetaDescripcion() { return this.esPersonas ? 'Diagnóstico' : 'Descripción del daño'; }
    get textoSolicitud() {
        return this.esPersonas ? 'Registrar la solicitud de pago (folio del reembolso)' : 'Registrar la solicitud de pago (reclamación a la aseguradora)';
    }
    get fechaMin() { return this.poliza ? this.poliza.inicio : null; }
    get fechaMax() { return this.poliza ? this.poliza.fin : null; }

    // ===== Documentos =====
    // Lo que la IA encontró en los documentos llena los campos vacíos (no cambia lo que ya se capturó).
    async handleLeidos(e) {
        const { datos, montoFacturas, clabeTexto, tiposDocumento } = e.detail || {};
        const d = datos || {};
        const personas = this.esPersonas;
        const llenos = [];
        const cambios = {};
        const poner = (campo, valor, etiqueta) => {
            if (valor === null || valor === undefined || valor === '' || this.form[campo]) { return; }
            cambios[campo] = valor;
            llenos.push(etiqueta);
        };
        poner('tipo', this.valorDe(this.picklists.tipo, d.tipo), 'tipo');
        poner('causa', this.valorDe(this.picklists.causa, d.causa), 'causa');
        poner('fecha', FECHA_ISO.test(d.fechaSiniestro || '') ? d.fechaSiniestro : null, 'fecha');
        poner('diagnostico', d.diagnostico ? String(d.diagnostico).slice(0, 255) : null, personas ? 'diagnóstico' : 'descripción');
        if (personas) {
            poner('fechaAtencion', FECHA_ISO.test(d.fechaAtencion || '') ? d.fechaAtencion : null, 'fecha de atención');
            poner('hospital', d.hospital, 'hospital');
        } else {
            poner('lugar', d.lugar ? String(d.lugar).slice(0, 255) : null, 'lugar');
        }
        poner('numeroAseguradora', d.numeroSiniestro ? sinEtiqueta(d.numeroSiniestro).slice(0, 255) : null, 'número de siniestro');
        poner('observaciones', d.observaciones, 'observaciones');
        this.form = { ...this.form, ...cambios };
        // Un reembolso trae su solicitud de pago, igual que al elegirlo a mano.
        if (cambios.tipo && personas) { this.conSolicitud = cambios.tipo === 'Reembolso' || this.conSolicitud; }
        // Solicitud de pago: monto (el de las facturas XML o el que encontró la IA), fecha de recepción, referencia y
        // documentación.
        const fin = d.pago && numeroONulo(d.pago.pagado) > 0 ? d.pago : null;
        // Lo reclamado: lo que sumó la IA (todas las facturas, PDF o XML, sin repetir la misma); si no, la suma de las
        // facturas XML; si tampoco, el monto reclamado del finiquito.
        const monto = numeroONulo(d.montoReclamado) || (montoFacturas !== null && montoFacturas !== undefined ? montoFacturas : null)
            || (fin ? numeroONulo(fin.montoReclamado) : null);
        const documentos = tiposDocumento || [];
        const fechaRecepcion = FECHA_ISO.test(d.fechaRecepcion || '') ? d.fechaRecepcion : null;
        // CLABE del reembolso: la que viene escrita en los documentos (revisada con su dígito de control) o, si no se
        // encontró así, la que leyó la IA, solo si su dígito de control es correcto.
        const clabeDocs = d.clabe ? String(d.clabe).replace(/[^0-9]/g, '') : '';
        const clabe = clabeValida(clabeTexto) ? clabeTexto : (clabeValida(clabeDocs) ? clabeDocs : null);
        const clabeMala = clabeDocs && !clabe ? ` La CLABE de los documentos (${clabeDocs}) no es válida: captúrala a mano.` : '';
        if (monto || d.referencia || fechaRecepcion || clabe || documentos.length) {
            this.inicialSolicitud = { monto, fechaRecepcion, clabe, referencia: d.referencia ? sinEtiqueta(d.referencia).slice(0, 255) : null, documentos };
            if (monto) { this.conSolicitud = true; llenos.push('monto reclamado'); }
            if (fechaRecepcion) { llenos.push('fecha de recepción'); }
            if (clabe) { this.conSolicitud = true; llenos.push('CLABE'); }
            if (documentos.length) { llenos.push('documentación ingresada'); }
        }
        // Finiquito: la solicitud ya viene pagada, con lo que no pagó la aseguradora.
        if (fin && !this.pago.activo) {
            this.conSolicitud = true;
            this.pago = {
                activo: true, monto: numeroONulo(fin.pagado), fecha: FECHA_ISO.test(fin.fecha || '') ? fin.fecha : hoyIso(),
                identificador: fin.folio ? sinEtiqueta(fin.folio).slice(0, 255) : (d.referencia ? sinEtiqueta(d.referencia).slice(0, 255) : ''),
                noCubierto: numeroONulo(fin.noCubierto), deducible: numeroONulo(fin.deducible), coaseguro: numeroONulo(fin.coaseguro)
            };
            llenos.push('pago de la aseguradora (finiquito)');
        }
        this.docsLeidos = { poliza: d.poliza || null, afectado: d.afectado || null, serie: d.serie || null };
        const afectado = await this.buscarAfectado(d);
        if (afectado) { llenos.unshift(personas ? 'asegurado' : (this.familia === 'autos' ? 'vehículo' : 'ubicación')); }
        const noEncontrado = !afectado && !this.elegidoId && d.afectado
            ? ` No se encontró a «${d.afectado}» en la póliza: elígelo en la lista.` : '';
        this.avisoDocumentos = (llenos.length
            ? `Se llenó desde los documentos: ${llenos.join(', ')}. Revísalo antes de registrar.`
            : 'Los documentos no traen datos nuevos para la captura.') + noEncontrado + clabeMala;
    }
    // Aviso si los documentos son de otra póliza o de otro asegurado (o vehículo) que el elegido.
    get avisoNoCoincide() {
        const d = this.docsLeidos;
        if (!d || !this.poliza) { return ''; }
        const avisos = [];
        const enDocs = numeroPoliza(d.poliza);
        const elegida = numeroPoliza(this.poliza.numero);
        if (enDocs && elegida && !enDocs.includes(elegida) && !elegida.includes(enDocs)) {
            avisos.push(`Los documentos son de la póliza ${d.poliza} y el siniestro se registra en la ${this.poliza.numero}.`);
        }
        const o = this.opciones.find((x) => x.id === this.elegidoId);
        if (o && this.esPersonas && d.afectado && !mismoNombre(d.afectado, o.nombre)) {
            avisos.push(`Los documentos son de ${d.afectado} y elegiste a ${o.nombre}.`);
        }
        if (o && this.familia === 'autos' && d.serie && !fold(`${o.detalle || ''} ${o.nombre || ''}`).includes(fold(d.serie))) {
            avisos.push(`Los documentos son del vehículo con serie ${d.serie} y elegiste ${o.nombre}.`);
        }
        return avisos.length ? `Revisa: ${avisos.join(' ')}` : '';
    }
    handlePagoActivo(e) { this.pago = { ...this.pago, activo: e.target.checked, fecha: this.pago.fecha || hoyIso() }; }
    handlePago(e) { this.pago = { ...this.pago, [e.target.dataset.campo]: e.detail.value }; }
    // Valor de una lista que corresponde al texto de la IA (por valor o etiqueta, sin acentos ni mayúsculas).
    valorDe(opciones, texto) {
        if (!texto) { return null; }
        const o = (opciones || []).find((x) => fold(x.value) === fold(texto) || fold(x.label) === fold(texto));
        return o ? o.value : null;
    }
    // Lo afectado según los documentos, si aún no se eligió: se busca en la póliza por certificado, serie o placas
    // y luego por nombre; se elige si queda uno (o el de nombre exacto).
    async buscarAfectado(d) {
        if (this.elegidoId || this.delRenglon || !this.poliza) { return false; }
        const personas = this.esPersonas;
        const buscados = (personas ? [d.certificado, d.afectado]
            : this.familia === 'autos' ? [d.serie, d.placas, d.afectado] : [d.lugar, d.afectado])
            .map((x) => (x ? String(x).trim() : '')).filter((x) => x.length >= 3);
        for (const t of buscados) {
            this.texto = t;
            // eslint-disable-next-line no-await-in-loop
            await this.buscar();
            const exacto = this.opciones.filter((o) => fold(o.nombre) === fold(d.afectado));
            const elegido = this.opciones.length === 1 ? this.opciones[0] : (exacto.length === 1 ? exacto[0] : null);
            if (elegido) {
                this.elegidoId = elegido.id;
                this.ajustarCobertura();
                this.sugerirCorreo();
                return true;
            }
        }
        // Sin uno claro: la lista completa para elegir a mano.
        if (buscados.length) {
            this.texto = '';
            await this.buscar();
        }
        return false;
    }

    // ===== Guardar =====
    async guardar() {
        this.error = '';
        if (!this.poliza) { this.error = 'Elige la póliza.'; return; }
        if (!this.elegidoId) { this.error = `Elige ${this.esPersonas ? 'al asegurado afectado' : (this.familia === 'autos' ? 'el vehículo afectado' : 'la ubicación afectada')}.`; return; }
        const campos = [...this.template.querySelectorAll('.siniestro lightning-input, .siniestro lightning-combobox, .siniestro lightning-textarea')];
        if (!campos.reduce((v, c) => c.reportValidity() && v, true)) { return; }
        const docs = this.template.querySelector('c-documentos-siniestro');
        // Una factura no se reclama dos veces: si ya está en un siniestro o viene repetida, no se registra.
        if (docs) {
            this.guardando = true;
            this.textoGuardando = 'Revisando facturas';
            let repetidas = [];
            try {
                repetidas = await docs.revisarFacturas();
            } catch (e) {
                this.error = this.mensaje(e);
                return;
            } finally {
                this.guardando = false;
            }
            if (repetidas.length) {
                this.error = `No se registró: ${repetidas.join('; ')}. Quita esas facturas en Documentos.`;
                return;
            }
        }
        const archivos = docs ? docs.archivosParaAdjuntar() : [];
        let solicitud = null;
        if (this.conSolicitud) {
            solicitud = this.template.querySelector('c-datos-solicitud-pago').valores();
            if (!solicitud) { return; }
            // Cada archivo con tipo tiene su documento en la lista de la solicitud, para adjuntarlo ahí.
            const tipos = docs ? docs.tiposEntregados() : [];
            if (tipos.length) {
                solicitud = { ...solicitud, documentos: [...new Set([...(solicitud.documentos || []), ...tipos])] };
            }
        }
        // Pago de la aseguradora (finiquito): solo con solicitud.
        let pago = null;
        if (solicitud && this.pago.activo) {
            const camposPago = [...this.template.querySelectorAll('.pago lightning-input')];
            if (!camposPago.reduce((v, c) => c.reportValidity() && v, true)) { return; }
            pago = {
                monto: numeroONulo(this.pago.monto), fecha: this.pago.fecha, identificador: this.pago.identificador || null,
                noCubierto: numeroONulo(this.pago.noCubierto), deducible: numeroONulo(this.pago.deducible), coaseguro: numeroONulo(this.pago.coaseguro)
            };
        }
        this.guardando = true;
        this.textoGuardando = 'Registrando';
        try {
            const personas = this.esPersonas;
            const r = await crearSiniestro({ datosJson: JSON.stringify({
                ...this.form, coberturaId: this.form.coberturaId || null, policyId: this.poliza.id,
                participanteId: personas ? this.elegidoId : null, bienId: personas ? null : this.elegidoId,
                hospital: personas ? this.form.hospital : null, fechaAtencion: personas ? this.form.fechaAtencion : null,
                lugar: personas ? null : this.form.lugar, solicitud, pago
            }) });
            await this.adjuntar(r, archivos);
            this.creado = r;
            this.dispatchEvent(new CustomEvent('creado', { detail: { claimId: r.claimId, folio: r.folio } }));
            this.dispatchEvent(new ShowToastEvent({ title: 'Siniestro', variant: 'success', message: `Se registró el siniestro ${r.folio}.` }));
        } catch (e) {
            this.error = this.mensaje(e);
        } finally {
            this.guardando = false;
        }
    }
    // Adjunta al siniestro, a su solicitud y al documento de su tipo los archivos que se subieron en Documentos.
    async adjuntar(r, archivos) {
        this.adjuntados = 0;
        this.porSubir = [];
        let i = 0;
        for (const a of archivos) {
            i++;
            if (a.tamano > MAX_ADJUNTO) { this.porSubir.push(a.nombre); continue; }
            this.textoGuardando = `Adjuntando documento ${i} de ${archivos.length}`;
            try {
                // eslint-disable-next-line no-await-in-loop
                const base64 = await leerBase64(a.file);
                // eslint-disable-next-line no-await-in-loop
                await adjuntarArchivo({ claimId: r.claimId, solicitudId: r.solicitudId || null, nombre: a.nombre, base64,
                    tipoDocumentoId: a.tipoDocumentoId || null, uuidFactura: a.uuid || null });
                this.adjuntados++;
            } catch (e) {
                this.porSubir.push(a.nombre);
            }
        }
        this.porSubir = [...this.porSubir];
    }
    get destinoArchivos() { return this.creado ? (this.creado.solicitudId || this.creado.claimId) : null; }
    get textoArchivos() {
        const partes = [];
        if (this.adjuntados) {
            partes.push(`Se adjuntaron ${this.adjuntados} documento(s) al siniestro${this.creado && this.creado.solicitudId ? ' y a su solicitud de pago' : ''}.`);
        }
        if (this.porSubir.length) {
            partes.push(`Sube aquí: ${this.porSubir.join(', ')} (pesan más de 3 MB o no se pudieron adjuntar).`);
        }
        if (!partes.length) {
            if (this.creado && this.creado.solicitudId) {
                partes.push(this.esPersonas ? 'Adjunta los documentos del reembolso (facturas, informe médico, estudios…).'
                    : 'Adjunta los documentos de la reclamación (fotos, presupuesto, facturas…).');
            } else {
                partes.push('Adjunta los documentos del siniestro.');
            }
        } else if (!this.porSubir.length) {
            partes.push('Si falta alguno, súbelo aquí.');
        }
        return partes.join(' ');
    }
    handleArchivos(e) {
        const n = (e.detail.files || []).length;
        this.dispatchEvent(new ShowToastEvent({ title: 'Documentos', variant: 'success', message: `${n} archivo(s) adjuntado(s).` }));
    }
    get enAccion() { return this.objectApiName === 'InsurancePolicy' && !this.enModal; }
    abrirSiniestro() {
        const id = this.creado.claimId;
        // En la ventana de la póliza, quien la abrió navega al siniestro.
        if (this.enModal) { this.dispatchEvent(new CustomEvent('cerrar', { detail: { claimId: id, abrir: true } })); return; }
        if (this.enAccion) { this.dispatchEvent(new CloseActionScreenEvent()); }
        this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, objectApiName: 'Claim', actionName: 'view' } });
    }
    otro() {
        this.creado = null;
        this.elegidoId = null;
        this.form = { ...this.form, tipo: null, causa: null, fecha: null, diagnostico: '', hospital: '', fechaAtencion: null, lugar: '',
            numeroAseguradora: '', observaciones: '' };
        this.conSolicitud = false;
        this.inicialSolicitud = null;
        this.avisoDocumentos = '';
        this.docsLeidos = null;
        this.pago = { ...PAGO_VACIO };
        this.adjuntados = 0;
        this.porSubir = [];
        this.correoEditado = false;
        this.ajustarCobertura();
        this.sugerirCorreo();
    }
    cancelar() {
        if (this.enModal) { this.dispatchEvent(new CustomEvent('cerrar', { detail: { claimId: this.creado ? this.creado.claimId : null } })); return; }
        if (this.enAccion) { this.dispatchEvent(new CloseActionScreenEvent()); return; }
        this[NavigationMixin.Navigate]({ type: 'standard__objectPage', attributes: { objectApiName: 'Claim', actionName: 'home' } });
    }
    get enCaptura() { return !this.creado; }

    mensaje(e) { return (e && e.body && e.body.message) || (e && e.message) || 'Ocurrió un error.'; }
}
