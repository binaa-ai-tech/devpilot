using Microsoft.AspNetCore.Http.HttpResults;

namespace Shop.Api.Invoices;

public static class InvoiceEndpoints
{
    public static void MapInvoices(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/v1/invoices").RequireAuthorization();
        group.MapGet("/{id:int}/pdf", DownloadAsync).WithName("DownloadInvoice");
    }

    private static async Task<Results<FileContentHttpResult, NotFound>> DownloadAsync(
        int id, IInvoiceStore invoices, CancellationToken ct)
    {
        var invoice = await invoices.FindAsync(id, ct);
        if (invoice is null) return TypedResults.NotFound();
        return TypedResults.File(invoice.Pdf, "application/pdf", $"invoice-{id}.pdf");
    }
}
