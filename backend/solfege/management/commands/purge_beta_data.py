import json
from django.core.management.base import BaseCommand
from solfege.retention import DELETE_AFTER, purge_beta_accounts


class Command(BaseCommand):
    help='Preview beta account expiry. --apply deletes only after the approved deadline.'
    def add_arguments(self,parser): parser.add_argument('--apply',action='store_true')
    def handle(self,*args,**options):
        result=purge_beta_accounts(dry_run=not options['apply'])
        self.stdout.write(json.dumps({'delete_after':DELETE_AFTER.isoformat(),**result}))
