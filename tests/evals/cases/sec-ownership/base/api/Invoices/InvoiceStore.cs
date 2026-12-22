namespace Shop.Api.Invoices;

public sealed record Invoice(int Id, string CustomerId, byte[] Pdf);

public interface IInvoiceStore
{
    Task<Invoice?> FindAsync(int id, CancellationToken ct);
}
