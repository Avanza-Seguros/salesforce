import { LightningElement, api, wire } from "lwc";
import { getRecord, getFieldValue } from "lightning/uiRecordApi";
import getInstallmentsByPolicy from "@salesforce/apex/PolicyInstallmentsController.getInstallmentsByPolicy";
import getTodayExchangeRate from "@salesforce/apex/PolicyInstallmentsController.getTodayExchangeRate";
import PREMIUM_FIELD from "@salesforce/schema/InsurancePolicy.PremiumAmount";
import INSURED_SUBJECT_FIELD from "@salesforce/schema/InsurancePolicy.insuredSubject__c";
import EFFECTIVE_DATE_FIELD from "@salesforce/schema/InsurancePolicy.EffectiveDate";
import PREMIUM_PAYMENT_END_FIELD from "@salesforce/schema/InsurancePolicy.premiumPaymentEndDate__c";
import CURRENCY_FIELD from "@salesforce/schema/InsurancePolicy.Moneda__c";
import { buildRows, dayMonthYear, isFleet } from "./installmentRows";

const COLUMNS = [
	{
		label: "Cuota",
		fieldName: "installmentUrl",
		type: "url",
		initialWidth: 170,
		typeAttributes: { label: { fieldName: "sequenceLabel" }, target: "_self" },
		cellAttributes: { class: { fieldName: "statusClass" } }
	},
	{
		label: "Recibo",
		fieldName: "receiptLabel",
		type: "text",
		initialWidth: 115,
		cellAttributes: { class: { fieldName: "statusClass" } }
	},
	{
		label: "Vence",
		fieldName: "dueDate__c",
		type: "date-local",
		initialWidth: 105
	},
	{
		label: "Fecha de pago",
		fieldName: "paymentDate",
		type: "date-local",
		initialWidth: 115
	},
	{
		label: "Esperado",
		fieldName: "expectedAmount__c",
		type: "currency",
		initialWidth: 125,
		cellAttributes: { alignment: "right", class: { fieldName: "amountClass" } }
	},
	{
		label: "Conciliado",
		fieldName: "matchedAmount__c",
		type: "currency",
		initialWidth: 125,
		cellAttributes: { alignment: "right", class: { fieldName: "amountClass" } }
	},
	{
		label: "Pendiente",
		fieldName: "outstandingAmount__c",
		type: "currency",
		initialWidth: 125,
		cellAttributes: { alignment: "right", class: { fieldName: "amountClass" } }
	},
	{
		label: "Estado",
		fieldName: "installmentStatus__c",
		type: "text",
		initialWidth: 110,
		cellAttributes: { class: { fieldName: "statusClass" } }
	},
	{
		label: "Días mora",
		fieldName: "daysOverdue",
		type: "number",
		initialWidth: 80,
		cellAttributes: {
			alignment: "right",
			class: { fieldName: "overdueClass" }
		}
	},
	{
		label: "Período que cubre el recibo",
		fieldName: "coveragePeriod",
		type: "text",
		initialWidth: 215
	}
];

// En una flotilla o colectiva el primer nivel es la fecha o el inciso, no una cuota: la primera
// columna es texto y el enlace a la cuota va en el número de recibo.
const FLEET_COLUMNS = [
	{
		label: "Fecha / inciso",
		fieldName: "sequenceLabel",
		type: "text",
		initialWidth: 230,
		wrapText: true,
		cellAttributes: { class: { fieldName: "statusClass" } }
	},
	{
		label: "Bien o asegurado",
		fieldName: "subjectUrl",
		type: "url",
		initialWidth: 230,
		wrapText: true,
		typeAttributes: { label: { fieldName: "subjectLabel" }, target: "_self" },
		cellAttributes: { class: { fieldName: "subjectClass" } }
	},
	{
		label: "Recibo",
		fieldName: "installmentUrl",
		type: "url",
		initialWidth: 115,
		typeAttributes: { label: { fieldName: "receiptLabel" }, target: "_self" },
		cellAttributes: { class: { fieldName: "statusClass" } }
	},
	...COLUMNS.slice(2)
];

// En una póliza de largo plazo el primer nivel es el año de póliza, que no es una cuota: la primera
// columna es texto (el año con su resumen, o la cuota) y el enlace a la cuota va en el número de recibo.
const YEAR_COLUMNS = [
	{
		label: "Año / cuota",
		fieldName: "sequenceLabel",
		type: "text",
		initialWidth: 300,
		wrapText: true,
		cellAttributes: { class: { fieldName: "statusClass" } }
	},
	FLEET_COLUMNS[2],
	...COLUMNS.slice(2)
];

const ALL_YEARS = "todos";
const FOREIGN_CURRENCIES = ["UDI", "USD"];
const RATE_FORMAT = new Intl.NumberFormat("es-MX", {
	maximumFractionDigits: 6
});

/** Las columnas de importes en la moneda de la póliza (la UDI no tiene símbolo: sale «UDI 3,915.50»). */
function inCurrency(columns, currencyCode) {
	return columns.map((column) => {
		if (column.type !== "currency") {
			return column;
		}
		return {
			...column,
			typeAttributes: { currencyCode, currencyDisplayAs: "symbol" }
		};
	});
}

/** Hoy en la zona horaria del usuario, como "AAAA-MM-DD". */
function todayIso() {
	const now = new Date();
	const pad = (value) => String(value).padStart(2, "0");
	return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

const GROUP_OPTIONS = [
	{ label: "Por fecha", value: "fecha" },
	{ label: "Por inciso", value: "inciso" }
];

export default class PolicyInstallments extends LightningElement {
	@api recordId;

	rows = [];
	records = [];
	groupBy = "fecha";
	groupOptions = GROUP_OPTIONS;
	fleet = false;
	byYear = false;
	yearFilter = ALL_YEARS;
	expandedRows = [];
	totals = { expected: 0, matched: 0, outstanding: 0, estimated: 0, count: 0 };
	todayRate = {};
	requestedRateFor;
	error;
	loaded = false;

	policy = {};

	// Lo que asegura y el fin del pago de primas son opcionales: quien no tenga permiso sobre esos
	// campos sigue viendo la tabla, sin agrupar por año.
	@wire(getRecord, {
		recordId: "$recordId",
		fields: [PREMIUM_FIELD],
		optionalFields: [
			INSURED_SUBJECT_FIELD,
			EFFECTIVE_DATE_FIELD,
			PREMIUM_PAYMENT_END_FIELD,
			CURRENCY_FIELD
		]
	})
	wiredPolicy(result) {
		this.policy = result;
		this.loadTodayRate();
		if (result.data && this.loaded) {
			this.rebuild();
		}
	}

	@wire(getInstallmentsByPolicy, { policyId: "$recordId" })
	wiredInstallments({ data, error }) {
		if (data) {
			this.records = data;
			this.fleet = isFleet(data);
			this.rebuild();
			this.error = undefined;
			this.loaded = true;
		} else if (error) {
			this.error =
				(error.body && error.body.message) ||
				"No se pudieron cargar las cuotas.";
			this.rows = [];
			this.loaded = true;
		}
	}

	rebuild() {
		const built = buildRows(this.records, this.groupBy, this.longTerm);
		this.rows = built.rows;
		this.totals = built.totals;
		this.byYear = built.byYear;
		if (this.byYear) {
			// Una póliza de largo plazo llega a tener cientos de cuotas: se abren el año en curso y
			// los que tienen algo por cobrar.
			this.expandedRows = this.rows
				.filter((row) => row.isCurrent || row.hasOpen)
				.map((row) => row.Id);
			return;
		}
		// En una flotilla se abren las fechas (o los incisos) para ver los recibos de entrada; los
		// recibos reemplazados siguen plegados.
		this.expandedRows = this.fleet ? this.rows.map((row) => row.Id) : [];
	}

	/** Inicio y hoy de una póliza de largo plazo; null en una póliza anual. */
	get longTerm() {
		const start = getFieldValue(this.policy.data, EFFECTIVE_DATE_FIELD);
		if (!this.premiumPaymentEnd || !start) {
			return null;
		}
		return { start: start.slice(0, 10), today: todayIso() };
	}

	get premiumPaymentEnd() {
		return getFieldValue(this.policy.data, PREMIUM_PAYMENT_END_FIELD);
	}

	/** Hasta cuándo paga primas, o desde cuándo ya no paga. */
	get premiumPaymentNotice() {
		const end = this.premiumPaymentEnd;
		if (!end) {
			return null;
		}
		return end > todayIso()
			? `Póliza de largo plazo: paga primas hasta el ${dayMonthYear(end)}. Las cuotas de cada año se añaden antes de su aniversario.`
			: `Pago de primas terminado el ${dayMonthYear(end)}.`;
	}

	get yearOptions() {
		return [
			{ label: "Todos los años", value: ALL_YEARS },
			...this.rows.map((row) => ({
				label: `Año ${row.yearNumber}${row.isCurrent ? " (en curso)" : ""}`,
				value: String(row.yearNumber)
			}))
		];
	}

	handleYearChange(event) {
		this.yearFilter = event.detail.value;
		if (this.yearFilter !== ALL_YEARS) {
			this.expandedRows = [`anio-${this.yearFilter}`];
		}
	}

	/** Filas que se ven: todas o solo las del año elegido. */
	get visibleRows() {
		if (!this.byYear || this.yearFilter === ALL_YEARS) {
			return this.rows;
		}
		return this.rows.filter(
			(row) => String(row.yearNumber) === this.yearFilter
		);
	}

	handleGroupChange(event) {
		this.groupBy = event.detail.value;
		this.rebuild();
	}

	get columns() {
		let columns = this.byYear ? YEAR_COLUMNS : COLUMNS;
		if (this.fleet) {
			columns = FLEET_COLUMNS;
		}
		return inCurrency(columns, this.currencyCode);
	}

	/** El tipo de hoy de la moneda de la póliza, para el pie en pesos. */
	loadTodayRate() {
		const code = this.currencyCode;
		if (!FOREIGN_CURRENCIES.includes(code) || this.requestedRateFor === code) {
			return;
		}
		this.requestedRateFor = code;
		getTodayExchangeRate({ currencyCode: code })
			.then((rate) => {
				this.todayRate = rate || {};
			})
			.catch(() => {
				this.todayRate = {};
			});
	}

	/** Una póliza en UDI o dólares muestra también sus totales en pesos. */
	get showsPesos() {
		return this.hasRows && FOREIGN_CURRENCIES.includes(this.currencyCode);
	}

	get matchedMxnTotal() {
		return this.totals.matchedMxn;
	}

	get outstandingMxnTotal() {
		return this.totals.outstandingMxn;
	}

	get missingMxn() {
		return !!this.totals.missingMxn;
	}

	/** «1 UDI = 8.951775 pesos al 03/12/2026», o «sin tipo de cambio». */
	get todayRateText() {
		const { value, rateDate } = this.todayRate || {};
		if (value === null || value === undefined) {
			return "sin tipo de cambio";
		}
		const day = rateDate ? ` al ${dayMonthYear(rateDate)}` : "";
		return `1 ${this.currencyCode} = ${RATE_FORMAT.format(value)} pesos${day}`;
	}

	/** Moneda de la póliza; sin ella, pesos. */
	get currencyCode() {
		return getFieldValue(this.policy.data, CURRENCY_FIELD) || "MXN";
	}

	/** Filas que tienen algo colgando (recibos reemplazados, los recibos de un inciso o las cuotas de un año). */
	get expandableIds() {
		const ids = [];
		const walk = (rows) =>
			rows.forEach((row) => {
				if (row._children) {
					ids.push(row.Id);
					walk(row._children);
				}
			});
		walk(this.rows);
		return ids;
	}

	get hasReplacedReceipts() {
		return this.expandableIds.length > 0;
	}

	get hasYearFilter() {
		return this.byYear && this.rows.length > 1;
	}

	expandAll() {
		this.expandedRows = this.expandableIds;
	}

	collapseAll() {
		this.expandedRows = [];
	}

	/** Filas visibles: las del primer nivel y las de los grupos abiertos. */
	get visibleRowCount() {
		const open = new Set(this.expandedRows);
		const count = (rows) =>
			rows.reduce(
				(total, row) =>
					total +
					1 +
					(row._children && open.has(row.Id) ? count(row._children) : 0),
				0
			);
		return count(this.visibleRows);
	}

	/**
	 * Con muchas filas la tabla tiene su propio alto y se desplaza por dentro: así la barra
	 * horizontal se ve sin bajar hasta el final de la página.
	 */
	get tableClass() {
		return this.visibleRowCount > 12 ? "table-scroll" : "";
	}

	handleToggle(event) {
		const { name, isExpanded } = event.detail;
		const open = new Set(this.expandedRows);
		if (isExpanded) {
			open.add(name);
		} else {
			open.delete(name);
		}
		this.expandedRows = [...open];
	}

	get hasRows() {
		return this.rows.length > 0;
	}

	get isEmpty() {
		return this.loaded && !this.error && this.rows.length === 0;
	}

	get cardTitle() {
		const title = this.fleet ? "Recibos por inciso" : "Cuotas del plan de pago";
		return this.hasRows ? `${title} (${this.totals.count})` : title;
	}

	/** Qué asegura la póliza: el bien o el nombre de cada asegurado, una sola vez y no en cada fila. */
	get insuredSubject() {
		return getFieldValue(this.policy.data, INSURED_SUBJECT_FIELD);
	}

	get premiumAmount() {
		return getFieldValue(this.policy.data, PREMIUM_FIELD);
	}

	/** Lo que cuenta para el cobro: sin las canceladas ni las condonadas. */
	get expectedTotal() {
		return this.totals.expected;
	}

	get matchedTotal() {
		return this.totals.matched;
	}

	get outstandingTotal() {
		return this.totals.outstanding;
	}

	/** Parte de lo esperado que sale de cuotas estimadas: sin recibo de la aseguradora todavía. */
	get hasEstimated() {
		return this.totals.estimated > 0;
	}

	get estimatedTotal() {
		return this.totals.estimated;
	}
}
