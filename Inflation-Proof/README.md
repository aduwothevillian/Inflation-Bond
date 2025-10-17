# Inflation-Protected Bond System

A Clarity smart contract implementation of Treasury Inflation-Protected Securities (TIPS) on the Stacks blockchain. This contract enables the creation, transfer, and redemption of bonds with inflation-adjusted principal values and periodic coupon payments indexed to Consumer Price Index (CPI) data.

## Overview

The Inflation-Protected Bond System provides a decentralized mechanism for issuing bonds that protect investors against inflation. Similar to traditional TIPS, the principal value of bonds adjusts based on CPI movements, ensuring that the real value of investments is maintained over time.

## Key Features

- **CPI-Indexed Principal**: Bond principal adjusts automatically based on inflation data
- **Periodic Coupon Payments**: Regular interest payments calculated on inflation-adjusted principal
- **Transferable Ownership**: Bonds can be transferred between holders with proportional balance tracking
- **Oracle-Based CPI Updates**: Authorized oracles submit Consumer Price Index data
- **Maturity-Based Redemption**: Bonds can be redeemed at or after maturity for full inflation-adjusted value
- **Emergency Controls**: Contract owner can pause operations and manage system parameters
- **Partial Ownership**: Supports fractional bond ownership and proportional benefit distribution

## Technical Architecture

### Core Components

**Bond Structure**
Each bond contains:
- Original issuer and current holder addresses
- Initial principal amount in microSTX
- Annual coupon rate (basis points, scaled by 10,000)
- Issuance and maturity block heights
- Issuance CPI value for adjustment calculations
- Redemption status and interest payment tracking

**CPI Data Management**
- Oracle-submitted CPI values recorded per block height
- Historical lookback mechanism for retrieving latest available CPI
- Validation of CPI data freshness and integrity

**Ownership Ledger**
- Tracks partial ownership amounts per holder per bond
- Enables proportional coupon and redemption payments
- Supports bond transfer functionality

## Contract Functions

### Public Functions

**Bond Lifecycle**

`create-inflation-protected-bond`
- Creates a new inflation-protected bond
- Parameters: principal amount, annual coupon rate, blocks until maturity
- Returns: bond identifier
- Transfers STX from issuer to contract

`execute-bond-transfer`
- Transfers bond ownership (full or partial) to another address
- Parameters: bond identifier, recipient address, transfer amount
- Updates ownership ledger and bond holder if full transfer

`withdraw-coupon-payment`
- Claims accrued coupon payment for bond holder
- Parameters: bond identifier
- Calculates proportional payment based on ownership percentage
- Can only be claimed before bond maturity

`redeem-matured-bond`
- Redeems bond at or after maturity
- Parameters: bond identifier
- Returns inflation-adjusted principal plus final coupon payment
- Proportional to holder's ownership amount

**Oracle Management**

`register-authorized-oracle`
- Adds an authorized oracle address
- Owner-only function
- Parameters: oracle principal address

`revoke-oracle-authorization`
- Removes oracle authorization
- Owner-only function
- Parameters: oracle principal address

`submit-cpi-data`
- Submits new CPI value to the contract
- Oracle-only function
- Parameters: CPI value (scaled by 1,000,000)

**Administrative Controls**

`activate-emergency-pause`
- Pauses all contract operations
- Owner-only function

`deactivate-emergency-pause`
- Resumes contract operations
- Owner-only function

`modify-minimum-bond-amount`
- Updates minimum required bond principal
- Owner-only function
- Parameters: new minimum amount in microSTX

`execute-emergency-withdrawal`
- Allows owner to withdraw from treasury in emergency
- Owner-only function
- Parameters: withdrawal amount

### Read-Only Functions

`retrieve-bond-details`
- Returns complete bond information
- Parameters: bond identifier

`retrieve-bond-ownership`
- Returns ownership amount for specific holder and bond
- Parameters: owner address, bond identifier

`retrieve-latest-cpi-value`
- Returns most recent CPI value from oracle data

`retrieve-treasury-balance`
- Returns current contract treasury balance

`calculate-current-bond-value`
- Calculates inflation-adjusted value of bond principal
- Parameters: bond identifier

`calculate-outstanding-interest`
- Calculates accrued but unclaimed coupon payment
- Parameters: bond identifier

`check-bond-maturity-status`
- Returns whether bond has reached maturity
- Parameters: bond identifier

`retrieve-contract-metadata`
- Returns contract state including owner, pause status, bond count, and treasury balance

## Constants and Configuration

**Scaling Factors**
- CPI scaling: 1,000,000 (6 decimal places)
- Coupon rate denominator: 10,000 (basis points)
- Blocks per year: 52,560 (assuming ~10 minute blocks)

**Limits**
- Maximum coupon rate: 2,000 basis points (20% annual)
- Maximum maturity duration: 52,560,000 blocks (approximately 10 years)
- Minimum bond amount: 1,000,000 microSTX (1 STX)
- CPI lookback: 10 iterations of 100 blocks each