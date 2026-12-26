import unittest

from tool.audit_api import SERVER_ONLY, discrepancies, paths


class ApiAuditTest(unittest.TestCase):
    def test_ignores_comments_and_prefixes_but_keeps_complete_paths(self):
        source = """
          /// /api/cron
          const base = '/api/proxy/';
          final path = '/api/proxy/$kind';
          final query = '/api/search/one?q=example';
          final path2 = '/api/searchhistory';
        """
        self.assertEqual(paths(source), {"/api/search/one", "/api/searchhistory"})

    def test_server_only_paths_need_documentation_but_no_client_calls(self):
        documented = SERVER_ONLY | {"/api/login"}
        self.assertFalse(any(discrepancies(documented, {"/api/login"}).values()))
        self.assertTrue(any(discrepancies(documented, documented).values()))

    def test_same_count_does_not_hide_path_changes(self):
        errors = discrepancies(SERVER_ONLY | {"/api/login"}, {"/api/logout"})
        self.assertEqual(errors["文档缺少接口"], {"/api/logout"})
        self.assertEqual(errors["客户端缺少接口"], {"/api/login"})
