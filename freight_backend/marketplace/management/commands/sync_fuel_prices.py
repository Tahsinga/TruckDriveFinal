import requests
from django.core.management.base import BaseCommand
from marketplace.models import SystemConfiguration

class Command(BaseCommand):
    help = 'Syncs the global fuel price from an external source (Simulated)'

    def handle(self, *args, **options):
        self.stdout.write("Fetching latest fuel prices for Zimbabwe...")

        # In a real-world scenario, you would scrape ZERA or use a paid API like GlobalPetrolPrices
        # Example of what a scraper would do:
        # response = requests.get("https://www.zera.co.zw/")
        # fuel_price = parse_zera_html(response.content)

        # For this demonstration, we simulate an update based on current ZERA rates ($1.98 - $1.99)
        new_price = 1.98  # Updated to current real-world Zim rates from our web search

        config = SystemConfiguration.get_settings()
        config.fuel_price_usd = new_price
        config.save()

        self.stdout.write(self.style.SUCCESS(f"Successfully updated fuel price to ${new_price}"))
