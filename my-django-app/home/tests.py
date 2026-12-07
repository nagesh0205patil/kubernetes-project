from django.contrib.auth.models import User
from django.test import TestCase


class HomePageTests(TestCase):
    def test_home_page_status_code(self):
        response = self.client.get("/")
        self.assertEqual(response.status_code, 200)


class AuthenticationApiTests(TestCase):
    def test_signup_creates_user_and_returns_tokens(self):
        response = self.client.post(
            "/api/signup/",
            {"username": "newuser", "email": "new@example.com", "password": "StrongPass123!"},
            content_type="application/json",
        )

        self.assertEqual(response.status_code, 201)
        self.assertTrue(User.objects.filter(username="newuser").exists())
        self.assertIn("access", response.json())

    def test_login_accepts_valid_credentials(self):
        User.objects.create_user(
            username="loginuser",
            email="login@example.com",
            password="StrongPass123!",
        )

        response = self.client.post(
            "/api/login/",
            {"username": "loginuser", "password": "StrongPass123!"},
            content_type="application/json",
        )

        self.assertEqual(response.status_code, 200)
        self.assertIn("access", response.json())

    def test_login_rejects_invalid_credentials(self):
        response = self.client.post(
            "/api/login/",
            {"username": "unknown", "password": "wrong-password"},
            content_type="application/json",
        )

        self.assertEqual(response.status_code, 401)
