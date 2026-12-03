import { createElement } from "lwc";
import PolicyInstallments from "c/policyInstallments";
import { getRecord } from "lightning/uiRecordApi";
import getInstallmentsByPolicy from "@salesforce/apex/PolicyInstallmentsController.getInstallmentsByPolicy";

jest.mock(
	"@salesforce/apex/PolicyInstallmentsController.getInstallmentsByPolicy",
	() => {
		const { createApexTestWireAdapter } = require("@salesforce/sfdx-lwc-jest");
		return { default: createApexTestWireAdapter(jest.fn()) };
	},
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
		totals.forEach((total) => expect(total.currencyCode).toBe("UDI"));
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
