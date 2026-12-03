import { createElement } from "lwc";
import PolicyTerms from "c/policyTerms";
import getTermsByPolicy from "@salesforce/apex/PolicyTermsController.getTermsByPolicy";

jest.mock(
	"@salesforce/apex/PolicyTermsController.getTermsByPolicy",
	() => {
		const { createApexTestWireAdapter } = require("@salesforce/sfdx-lwc-jest");
		return { default: createApexTestWireAdapter(jest.fn()) };
	},
	{ virtual: true }
);

function term(overrides) {
	return {
		policyId: "0YT000000000001",
		policyNumber: "VI0002296993",
		period: "03/05/2017 - 03/05/2086",
		status: "Vigente",
		premium: 2917.56,
		paid: 0,
		outstanding: 0,
		documentCount: 0,
		documentIds: [],
		isCurrent: true,
		hasPrevious: false,
		renumbered: false,
		...overrides
	};
}

function render() {
	const element = createElement("c-policy-terms", { is: PolicyTerms });
	element.recordId = "0YT000000000001";
	document.body.appendChild(element);
	return element;
}

const flush = () => Promise.resolve().then(() => Promise.resolve());

describe("c-policy-terms", () => {
	afterEach(() => {
		while (document.body.firstChild) {
			document.body.removeChild(document.body.firstChild);
		}
	});

	it("cada vigencia muestra sus importes en su moneda", async () => {
		const element = render();
		getTermsByPolicy.emit([
			term({ currencyCode: "UDI" }),
			term({ policyId: "0YT000000000002" })
		]);
		await flush();

		const table = element.shadowRoot.querySelector("lightning-datatable");
		const amounts = table.columns.filter((c) => c.type === "currency");
		expect(amounts).toHaveLength(3);
		amounts.forEach((c) =>
			expect(c.typeAttributes).toEqual({
				currencyCode: { fieldName: "currencyCode" }
			})
		);
		expect(table.data.map((row) => row.currencyCode)).toEqual(["UDI", "MXN"]);
	});

	it("una póliza de largo plazo muestra hasta cuándo paga y lo explica", async () => {
		const element = render();
		getTermsByPolicy.emit([term({ premiumPaymentEndDate: "2027-05-03" })]);
		await flush();

		const table = element.shadowRoot.querySelector("lightning-datatable");
		expect(table.columns.map((c) => c.label)).toContain("Paga primas hasta");
		expect(table.data[0].premiumPaymentEndDate).toBe("2027-05-03");
		expect(element.shadowRoot.textContent).toContain("Póliza de largo plazo");
		expect(element.shadowRoot.textContent).not.toContain(
			"Es la única vigencia registrada"
		);
	});

	it("una póliza anual no muestra la columna ni el texto de largo plazo", async () => {
		const element = render();
		getTermsByPolicy.emit([term({ premiumPaymentEndDate: null })]);
		await flush();

		const table = element.shadowRoot.querySelector("lightning-datatable");
		expect(table.columns.map((c) => c.label)).not.toContain(
			"Paga primas hasta"
		);
		expect(element.shadowRoot.textContent).toContain(
			"Es la única vigencia registrada"
		);
	});
});
