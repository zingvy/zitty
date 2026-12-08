//
//  PasswordPromptDetectorTests.swift
//  TamioModuleTests
//

@testable import TamioModule
import XCTest

final class PasswordPromptDetectorTests: XCTestCase {
    func testSudoPrompt() {
        var detector = PasswordPromptDetector()
        detector.consume("[sudo] password for alice: ")
        XCTAssertEqual(detector.prompt()?.text, "[sudo] password for alice:")
        XCTAssertNil(detector.prompt(), "the same prompt is offered once")
    }

    func testPromptSplitAcrossPieces() {
        var detector = PasswordPromptDetector()
        detector.consume("[sudo] pass")
        XCTAssertNil(detector.prompt())
        detector.consume("word for alice: ")
        XCTAssertEqual(detector.prompt()?.text, "[sudo] password for alice:")
    }

    func testSSHAndMySQLPrompts() {
        var ssh = PasswordPromptDetector()
        ssh.consume("alice@example.com's password: ")
        XCTAssertEqual(ssh.prompt()?.text, "alice@example.com's password:")

        var mysql = PasswordPromptDetector()
        mysql.consume("Enter password: ")
        XCTAssertEqual(mysql.prompt()?.text, "Enter password:")
    }

    func testPromptAfterANSIPrefix() {
        var detector = PasswordPromptDetector()
        detector.consume("\u{1B}[1mPassword:\u{1B}[0m ")
        XCTAssertEqual(detector.prompt()?.text, "Password:")
    }

    func testChinesePrompt() {
        var detector = PasswordPromptDetector()
        detector.consume("[sudo] alice 的密码：")
        XCTAssertEqual(detector.prompt()?.text, "[sudo] alice 的密码：")
    }

    func testNewPasswordAndVerificationCodeAreNotOffered() {
        var newPassword = PasswordPromptDetector()
        newPassword.consume("New password: ")
        XCTAssertNil(newPassword.prompt())

        var verification = PasswordPromptDetector()
        verification.consume("Verification code: ")
        XCTAssertNil(verification.prompt())
    }

    func testShellPromptIsNotAPasswordPrompt() {
        var detector = PasswordPromptDetector()
        detector.consume("alice@example.com:~$ ")
        XCTAssertNil(detector.prompt())
    }

    func testSamePromptAfterAnErrorIsOfferedAgain() {
        var detector = PasswordPromptDetector()
        detector.consume("[sudo] password for alice: ")
        XCTAssertNotNil(detector.prompt())
        detector.consume("\r\nSorry, try again.\r\n[sudo] password for alice: ")
        XCTAssertEqual(detector.prompt()?.text, "[sudo] password for alice:")
    }

    func testDismissedPromptIsNotOfferedAgain() {
        var detector = PasswordPromptDetector()
        detector.consume("Password: ")
        XCTAssertNotNil(detector.prompt())
        detector.suppressCurrent()
        XCTAssertNil(detector.prompt())
    }

    func testRepaintWithoutANewLineIsNotOfferedAgain() {
        var detector = PasswordPromptDetector()
        detector.consume("Password: ")
        XCTAssertNotNil(detector.prompt())
        detector.consume("  ")
        XCTAssertNil(detector.prompt())
    }

    func testPasswordIsNotSearchable() {
        let saved = RDPassword(name: "MySQL root", username: "root", password: "s3cret-value", comment: "database")
        XCTAssertTrue(saved.isQualifiedForSearch(text: "mysql"))
        XCTAssertTrue(saved.isQualifiedForSearch(text: "root"))
        XCTAssertTrue(saved.isQualifiedForSearch(text: "database"))
        XCTAssertFalse(saved.isQualifiedForSearch(text: "s3cret"))
    }

    func testPasswordGroupRefusesAnEmptyName() {
        var group = RDPasswordGroup()
        group.insert(RDPassword(name: "  ", password: "x"))
        XCTAssertEqual(group.count, 0)
        group.insert(RDPassword(name: "MySQL root", password: "x"))
        XCTAssertEqual(group.count, 1)
    }
}
