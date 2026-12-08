import { createElement } from "lwc";
import PolicyInstallments from "c/policyInstallments";
import { getRecord } from "lightning/uiRecordApi";
import getInstallmentsByPolicy from "@salesforce/apex/PolicyInstallmentsController.getInstallmentsByPolicy";
import getTodayExchangeRate from "@salesforce/apex/PolicyInstallmentsController.getTodayExchangeRate";

jest.mock(
	"@salesforce/apex/PolicyInstallmentsController.getInstallmentsByPolicy",
	() => {
		const { createApexTestWireAdapter } = require("@salesforce/sfdx-lwc-jest");
		return { default: createApexTestWireAdapter(jest.fn()) };
	},
	{ virtual: true }
);

jest.mock(
	"@salesforce/apex/PolicyInstallmentsController.getTodayExchangeRate",
	() => ({ default: jest.fn() }),
	{ virtual: true }
);

/** Póliza tal como la devuelve el registro de la interfaz. */
function policyRecord(fields) {
	const record = {
		apiName: "InsurancePolicy",
		id: "0YT000000000001",
		fields: {}
	};
	Object.entries(fields).forEach(([name, value]) => {
		record.fields[name] = { value, displayValue: null };
	});
	return record;
}

function cuota(id, sequence, dueDate, status) {
	return {
		Id: id,
		Name: id,
		sequenceNumber__c: sequence,
		dueDate__c: dueDate,
		expectedAmount__c: 100,
		matchedAmount__c: status === "Conciliado" ? 100 : 0,
		outstandingAmount__c: status === "Conciliado" ? 0 : 100,
		installmentStatus__c: status,
		daysOverdue__c: 0,
		paymentPlan__r: { Name: "PP-1" }
	};
}

const LONG_TERM_INSTALLMENTS = [
	cuota("a1", 1, "2017-05-03", "Conciliado"),
	cuota("a2", 2, "2017-06-03", "Conciliado"),
	cuota("b1", 3, "2026-05-03", "Conciliado"),
	cuota("b2", 4, "2026-11-03", "Vencido")
];

function render() {
	const element = createElement("c-policy-installments", {
		is: PolicyInstallments
	});
	element.recordId = "0YT000000000001";
	document.body.appendChild(element);
	return element;
}

function flush() {
	return Promise.resolve().then(() => Promise.resolve());
}

describe("c-policy-installments", () => {
	beforeEach(() => {
		// El año en curso depende de hoy: se fija para que la prueba no cambie con la fecha.
		jest.useFakeTimers({
			now: new Date(2026, 10, 20, 12, 0, 0),
			doNotFake: ["nextTick", "queueMicrotask"]
		});
	});

	afterEach(() => {
		jest.useRealTimers();
		while (document.body.firstChild) {
			document.body.removeChild(document.body.firstChild);
		}
		jest.clearAllMocks();
	});

	it("una póliza en UDI suma en el pie lo pagado y lo pendiente en pesos, con el tipo de hoy", async () => {
		getTodayExchangeRate.mockResolvedValue({
			value: 8.951775,
			rateDate: "2026-12-03"
		});
		const element = render();
		const pagada = {
			...cuota("m1", 1, "2026-10-03", "Conciliado"),
			matchedAmountMxn__c: 890.5,
			outstandingAmountMxn__c: 0
		};
		const abierta = {
			...cuota("m2", 2, "2026-11-03", "Vencido"),
			matchedAmountMxn__c: 0,
			outstandingAmountMxn__c: 895.18
		};
		const cancelada = {
			...cuota("m3", 3, "2026-12-03", "Cancelado"),
			matchedAmountMxn__c: 0,
			outstandingAmountMxn__c: 880
		};
		getInstallmentsByPolicy.emit([pagada, abierta, cancelada]);
		getRecord.emit(policyRecord({ PremiumAmount: 1200, Moneda__c: "UDI" }));
		await flush();
		await flush();

		expect(getTodayExchangeRate).toHaveBeenCalledWith({ currencyCode: "UDI" });
		const text = element.shadowRoot.textContent;
		expect(text).toContain("En pesos: pagado");
		expect(text).toContain("1 UDI = 8.951775 pesos al 03/12/2026");
		const pesos = Array.from(
			element.shadowRoot.querySelectorAll("lightning-formatted-number")
		).filter((n) => n.currencyCode === "MXN");
		// La cancelada no suma, igual que en su moneda.
		expect(pesos.map((n) => n.value)).toEqual([890.5, 895.18]);
		expect(text).not.toContain("sin tipo de cambio");
	});

	it("sin tipo de cambio para un importe, lo dice y no lo suma en pesos", async () => {
		getTodayExchangeRate.mockResolvedValue({});
		const element = render();
		const sinTipo = {
			...cuota("n1", 1, "2026-11-03", "Vencido"),
			matchedAmountMxn__c: 0,
			outstandingAmountMxn__c: null
		};
		getInstallmentsByPolicy.emit([sinTipo]);
		getRecord.emit(policyRecord({ PremiumAmount: 1200, Moneda__c: "USD" }));
		await flush();
		await flush();

		const text = element.shadowRoot.textContent;
		expect(text).toContain("sin tipo de cambio");
		expect(text).toContain("Hay importes sin tipo de cambio para su fecha");
	});

	it("una póliza en pesos no muestra el pie en pesos", async () => {
		const element = render();
		getInstallmentsByPolicy.emit([cuota("p1", 1, "2026-11-03", "Vencido")]);
		getRecord.emit(policyRecord({ PremiumAmount: 1200, Moneda__c: "MXN" }));
		await flush();

		expect(element.shadowRoot.textContent).not.toContain("En pesos:");
		expect(getTodayExchangeRate).not.toHaveBeenCalled();
	});

	it("los importes salen en la moneda de la póliza", async () => {
		const element = render();
		getInstallmentsByPolicy.emit(LONG_TERM_INSTALLMENTS.slice(0, 2));
		getRecord.emit(policyRecord({ PremiumAmount: 1200, Moneda__c: "UDI" }));
		await flush();

		const grid = element.shadowRoot.querySelector("lightning-tree-grid");
		const amounts = grid.columns.filter((column) => column.type === "currency");
		expect(amounts).toHaveLength(3);
		amounts.forEach((column) =>
			expect(column.typeAttributes).toMatchObject({ currencyCode: "UDI" })
		);
		const totals = element.shadowRoot.querySelectorAll(
			"lightning-formatted-number"
		);
		// Los totales en su moneda; solo los dos del pie «En pesos» van en MXN.
		const enUdi = Array.from(totals).filter(
			(total) => total.currencyCode === "UDI"
		);
		const enPesos = Array.from(totals).filter(
			(total) => total.currencyCode === "MXN"
		);
		expect(enUdi.length).toBe(totals.length - 2);
		expect(enPesos).toHaveLength(2);
	});

	it("sin moneda en la póliza, los importes salen en pesos", async () => {
		const element = render();
		getInstallmentsByPolicy.emit(LONG_TERM_INSTALLMENTS.slice(0, 2));
		getRecord.emit(policyRecord({ PremiumAmount: 1200 }));
		await flush();

		const grid = element.shadowRoot.querySelector("lightning-tree-grid");
		grid.columns
			.filter((column) => column.type === "currency")
			.forEach((column) =>
				expect(column.typeAttributes).toMatchObject({ currencyCode: "MXN" })
			);
	});

	it("una póliza de largo plazo agrupa por año, abre el año en curso y avisa hasta cuándo paga", async () => {
		const element = render();
		getInstallmentsByPolicy.emit(LONG_TERM_INSTALLMENTS);
		getRecord.emit(
			policyRecord({
				PremiumAmount: 1200,
				EffectiveDate: "2017-05-03T06:00:00.000Z",
				premiumPaymentEndDate__c: "2099-05-03"
			})
		);
		await flush();

		const grid = element.shadowRoot.querySelector("lightning-tree-grid");
		expect(grid.data.map((row) => row.yearNumber)).toEqual([1, 10]);
		expect(grid.expandedRows).toEqual(["anio-10"]);
		// La fila del año no es una cuota: su texto va en una columna de texto, no en un enlace.
		expect(grid.columns[0]).toMatchObject({
			fieldName: "sequenceLabel",
			type: "text"
		});
		expect(grid.data[0].sequenceLabel).toMatch(
			/^Año 1 · 03\/05\/2017 – 03\/05\/2018/
		);
		expect(grid.columns[1]).toMatchObject({
			label: "Recibo",
			fieldName: "installmentUrl",
			type: "url"
		});
		const combobox = element.shadowRoot.querySelector("lightning-combobox");
		expect(combobox).not.toBeNull();
		expect(combobox.options.map((o) => o.value)).toEqual(["todos", "1", "10"]);
		expect(element.shadowRoot.textContent).toContain(
			"paga primas hasta el 03/05/2099"
		);
	});

	it("el filtro deja ver solo el año elegido", async () => {
		const element = render();
		getInstallmentsByPolicy.emit(LONG_TERM_INSTALLMENTS);
		getRecord.emit(
			policyRecord({
				PremiumAmount: 1200,
				EffectiveDate: "2017-05-03T06:00:00.000Z",
				premiumPaymentEndDate__c: "2099-05-03"
			})
		);
		await flush();

		const combobox = element.shadowRoot.querySelector("lightning-combobox");
		combobox.dispatchEvent(
			new CustomEvent("change", { detail: { value: "1" } })
		);
		await flush();

		const grid = element.shadowRoot.querySelector("lightning-tree-grid");
		expect(grid.data.map((row) => row.yearNumber)).toEqual([1]);
		expect(grid.expandedRows).toEqual(["anio-1"]);
	});

	it("con los años de pago cumplidos dice cuándo terminó", async () => {
		const element = render();
		getInstallmentsByPolicy.emit(LONG_TERM_INSTALLMENTS);
		getRecord.emit(
			policyRecord({
				PremiumAmount: 1200,
				EffectiveDate: "2017-05-03T06:00:00.000Z",
				premiumPaymentEndDate__c: "2022-08-30"
			})
		);
		await flush();

		expect(element.shadowRoot.textContent).toContain(
			"Pago de primas terminado el 30/08/2022."
		);
	});

	it("una póliza anual se ve como siempre, sin años ni aviso", async () => {
		const element = render();
		getInstallmentsByPolicy.emit([cuota("n1", 1, "2026-05-08", "Pendiente")]);
		getRecord.emit(
			policyRecord({
				PremiumAmount: 1200,
				EffectiveDate: "2026-05-08T06:00:00.000Z"
			})
		);
		await flush();

		const grid = element.shadowRoot.querySelector("lightning-tree-grid");
		expect(grid.data.map((row) => row.Id)).toEqual(["n1"]);
		expect(grid.columns[0]).toMatchObject({ label: "Cuota", type: "url" });
		expect(element.shadowRoot.querySelector("lightning-combobox")).toBeNull();
		expect(element.shadowRoot.textContent).not.toContain("paga primas");
	});

	it("si la póliza llega después que las cuotas, se vuelve a agrupar", async () => {
		const element = render();
		getInstallmentsByPolicy.emit(LONG_TERM_INSTALLMENTS);
		await flush();
		let grid = element.shadowRoot.querySelector("lightning-tree-grid");
		expect(grid.data[0].yearNumber).toBeUndefined();

		getRecord.emit(
			policyRecord({
				PremiumAmount: 1200,
				EffectiveDate: "2017-05-03T06:00:00.000Z",
				premiumPaymentEndDate__c: "2099-05-03"
			})
		);
		await flush();
		grid = element.shadowRoot.querySelector("lightning-tree-grid");
		expect(grid.data.map((row) => row.yearNumber)).toEqual([1, 10]);
	});
});
