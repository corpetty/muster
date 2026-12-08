import QtQuick
import QtQuick.Layouts

import Logos.Theme
import Logos.Controls

// Your LEZ account in this room (exo-dc66): the one a LEZ multisig's fees and deposits are paid
// from. It shows what the account holds, the funding code that lets someone pay it (on LEZ v0.4 an
// account no one has used can be paid only by its key, which the code carries), and pays someone
// else's code. Pure-render: `payer` and `payment` come in, the signals go out.
ColumnLayout {
    id: fund
    spacing: Theme.spacing.small

    property var payer: ({})        // lez_member_account(0): {base58, balance, fundingCode, line, lastPayment} | {error, detail}
    property var payment: ({})      // the last lez_pay: {tx, to, amount} | {error, detail}
    property var posted: []         // funding codes others posted in this room: [{who, code}]
    property var lezText            // base units → LEZ, exact
    property var lezBase            // LEZ → base units, "" when it is not an amount
    signal loadRequested()
    signal postRequested(string text)
    signal payRequested(string code, string amount)

    readonly property string code: String((fund.payer && fund.payer.fundingCode) || "")
    readonly property var last: (fund.payer && fund.payer.lastPayment) || null

    onVisibleChanged: if (visible) fund.loadRequested()
    Component.onCompleted: if (visible) fund.loadRequested()
    Timer { interval: 15000; repeat: true; running: fund.visible; onTriggered: fund.loadRequested() }
    // a payment that went out leaves nothing to send twice
    onPaymentChanged: if (fund.payment && fund.payment.tx) { payCode.text = ""; payAmount.text = ""; }

    LogosText {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        Layout.topMargin: Theme.spacing.small
        text: qsTr("Your LEZ account")
        color: Theme.palette.textSecondary
        font.pixelSize: MusterStyle.caption
    }
    LogosText {
        textFormat: Text.PlainText
        objectName: "lezFundingBalance"
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: fund.payer && fund.payer.error
              ? "⚠ " + String(fund.payer.error) + (fund.payer.detail ? ": " + String(fund.payer.detail) : "")
              : !(fund.payer && fund.payer.base58) ? qsTr("Reading it from the chain…")
              : fund.payer.balance === undefined ? qsTr("The chain did not answer: its balance is unknown.")
              : qsTr("Holds %1 LEZ").arg(fund.lezText(fund.payer.balance))
        color: fund.payer && fund.payer.error ? Theme.palette.warning : Theme.palette.text
        font.pixelSize: Theme.typography.secondaryText
    }
    LogosText {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        visible: fund.code.length > 0
        wrapMode: Text.WordWrap
        text: qsTr("A LEZ multisig's fees and deposits are paid from it. To receive LEZ, give someone your funding code. Payments to it are public.")
        color: Theme.palette.textSecondary
        font.pixelSize: MusterStyle.caption
    }
    Flow {
        Layout.fillWidth: true
        visible: fund.code.length > 0
        spacing: Theme.spacing.small
        CopyButton {
            objectName: "lezFundingCopy"
            value: fund.code
            label: qsTr("Copy funding code")
        }
        ActionButton {
            objectName: "lezFundingPost"
            text: qsTr("Post it in this room")
            variant: LogosButton.Variant.Secondary
            onClicked: fund.postRequested(fund.code)
        }
    }

    LogosText {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        Layout.topMargin: Theme.spacing.small
        visible: fund.code.length > 0
        text: qsTr("Send LEZ to someone's funding code")
        color: Theme.palette.textSecondary
        font.pixelSize: MusterStyle.caption
    }
    // a code posted in the room: one press fills it in, nothing to copy
    Repeater {
        model: fund.code.length > 0 ? fund.posted : []
        delegate: ActionButton {
            required property var modelData
            objectName: "lezPayPosted"
            Layout.fillWidth: true
            text: qsTr("Use %1's code").arg(modelData.who)
            variant: LogosButton.Variant.Secondary
            onClicked: { payCode.text = modelData.code; payAmount.forceActiveFocus(); }
        }
    }
    LogosTextField {
        id: payCode
        objectName: "lezPayCode"
        Layout.fillWidth: true
        visible: fund.code.length > 0
        placeholderText: qsTr("their funding code, muster:lez/…")
        font.family: MusterStyle.mono
    }
    RowLayout {
        Layout.fillWidth: true
        visible: fund.code.length > 0
        spacing: Theme.spacing.small
        LogosTextField {
            id: payAmount
            objectName: "lezPayAmount"
            Layout.fillWidth: true
            placeholderText: qsTr("amount, in LEZ")
        }
        ActionButton {
            objectName: "lezPaySend"
            readonly property string base: fund.lezBase(payAmount.text)
            enabled: base !== "" && base !== "0" && payCode.text.trim().length > 0
            text: base !== "" && base !== "0" ? qsTr("Send %1 LEZ").arg(fund.lezText(base)) : qsTr("Send")
            variant: LogosButton.Variant.Secondary
            onClicked: fund.payRequested(payCode.text.trim(), base)
        }
    }
    // what happened: a refusal in its own words, else the payment until the payee holds it
    LogosText {
        textFormat: Text.PlainText
        objectName: "lezPayResult"
        Layout.fillWidth: true
        readonly property bool bad: !!(fund.payment && fund.payment.error)
        visible: bad || fund.last !== null
        wrapMode: Text.WordWrap
        text: bad ? "⚠ " + String(fund.payment.detail || fund.payment.error)
              : fund.last === null ? ""
              : (fund.last.landed ? qsTr("✓ %1 LEZ arrived at %2") : qsTr("%1 LEZ sent to %2, waiting for a block…"))
                .arg(fund.lezText(fund.last.amount)).arg(String(fund.last.to).slice(0, 6) + "…" + String(fund.last.to).slice(-6))
        color: bad ? Theme.palette.error : Theme.palette.textSecondary
        font.pixelSize: MusterStyle.caption
    }
}
