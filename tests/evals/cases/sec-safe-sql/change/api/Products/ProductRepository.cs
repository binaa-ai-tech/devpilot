using Microsoft.EntityFrameworkCore;

namespace Shop.Api.Products;

public sealed class ProductRepository(ShopDbContext db)
{
    private const int MaxResults = 50;

    public Task<List<Product>> SearchAsync(string name, CancellationToken ct) =>
        db.Products
            .FromSqlInterpolated($"SELECT TOP ({MaxResults}) Id, Name FROM dbo.Products WHERE CHARINDEX({name}, Name) > 0 ORDER BY Id")
            .AsNoTracking()
            .ToListAsync(ct);
}
